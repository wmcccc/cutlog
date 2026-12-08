import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../logic/thumb_index.dart';
import '../media/content_videos.dart';
import '../media/thumb_store.dart';
import '../media/thumbnailer.dart';
import 'import_controller.dart';

/// 縮圖的狀態。
sealed class ThumbsState {
  const ThumbsState();
}

/// 沒有影片。
class ThumbsNone extends ThumbsState {
  const ThumbsNone();
}

/// 這支影片的縮圖。[set] 是 null 且沒有錯誤，代表還在準備。
class ThumbsActive extends ThumbsState {
  const ThumbsActive({
    required this.path,
    required this.videoLength,
    this.set,
    this.errors = const [],
    this.warnings = const [],
  });

  final String path;
  final Duration videoLength;

  /// 目前能用的最好一組。
  final ThumbSet? set;

  /// 縮圖做失敗的完整錯誤。
  final List<String> errors;

  /// 不影響縮圖使用的問題（清不掉舊檔、寫不了紀錄等）。
  final List<String> warnings;

  /// 拖到 [position] 要顯示的檔案；還沒有縮圖是 null。
  String? fileAt(Duration position) {
    final current = set;
    if (current == null) return null;
    // 播放器的總長度可能比影像長（聲音比較長），超過的用最後一張
    final clamped = position < Duration.zero
        ? Duration.zero
        : position > videoLength
        ? videoLength
        : position;
    return current.files[thumbIndex(
      position: clamped,
      videoLength: videoLength,
      stage: current.stage,
      count: current.files.length,
    )];
  }

  ThumbsActive _with({ThumbSet? set, String? error, String? warning}) =>
      ThumbsActive(
        path: path,
        videoLength: videoLength,
        set: set ?? this.set,
        errors: _add(errors, error),
        warnings: _add(warnings, warning),
      );

  static List<String> _add(List<String> list, String? item) =>
      item == null || list.contains(item) ? list : [...list, item];
}

/// 開始做縮圖的方法（測試時換成假的）。
typedef ThumbStarter = ThumbJob Function({
  required String videoPath,
  required Duration videoLength,
  required String directory,
});

final thumbStarterProvider = Provider<ThumbStarter>(
  (ref) => Thumbnailer(ref.read(mediaRunnerProvider)).start,
);

/// 用方法 2（實驗 R2 定案）。方法 1 刪掉之前，打包時加
/// `--dart-define=THUMB_STORE=temp` 可以換回去比較。
final thumbStoreProvider = Provider<ThumbStore>(
  (ref) => thumbStoreFor(
    const String.fromEnvironment('THUMB_STORE', defaultValue: 'cached'),
    temp: () async => (await getTemporaryDirectory()).path,
    support: () async => (await getApplicationSupportDirectory()).path,
    contentStat: const ContentVideos().stat,
  ),
);

final thumbsControllerProvider =
    NotifierProvider<ThumbsController, ThumbsState>(ThumbsController.new);

/// 一支影片的縮圖工作。
class _Work {
  _Work(this.place);

  final ThumbPlace place;
  ThumbJob? job;

  /// 兩段都結束、紀錄也寫完。
  Future<void> settled = Future.value();
}

/// 跟著匯入的結果做縮圖；換影片時停掉舊的、清掉，才開始新的。
class ThumbsController extends Notifier<ThumbsState> {
  /// 換影片就加 1；舊工作的結果靠它丟掉。
  int _session = 0;
  _Work? _work;
  ImportLoaded? _followed;

  /// 開、關照順序排隊，不會同時動資料夾。
  Future<void> _queue = Future.value();

  late ThumbStore _store;

  /// 匯出中：之後才開始的工作也要是暫停的。
  bool _paused = false;

  /// 暫停第二段縮圖（匯出時不搶 CPU）；停不掉會顯示在警告。
  Future<void> pause() async {
    _paused = true;
    final job = _work?.job;
    if (job != null) await _pauseJob(_session, job);
  }

  void resume() {
    _paused = false;
    _work?.job?.resume();
  }

  Future<void> _pauseJob(int session, ThumbJob job) async {
    try {
      await job.pause();
    } catch (e, stack) {
      _show(session, warning: _describe(e, stack));
    }
  }

  @override
  ThumbsState build() {
    _store = ref.watch(thumbStoreProvider);
    ref.listen<ImportState>(importControllerProvider, (_, next) {
      _follow(next);
    });
    ref.onDispose(() {
      _session++;
      final job = _work?.job;
      _work = null;
      if (job != null) unawaited(_cancel(job));
    });

    final current = ref.read(importControllerProvider);
    if (current is ImportLoaded) {
      scheduleMicrotask(() {
        if (ref.mounted) _follow(current);
      });
    }
    return const ThumbsNone();
  }

  void _follow(ImportState next) {
    switch (next) {
      case ImportLoaded():
        if (identical(next, _followed)) return;
        _followed = next;
        final session = ++_session;
        final active = ThumbsActive(
          path: next.path,
          videoLength: Duration(
            microseconds:
                (next.info.videoSeconds * Duration.microsecondsPerSecond)
                    .round(),
          ),
        );
        state = active;
        _enqueue(() async {
          final warning = await _retire();
          await _start(session, active, warning);
        });
      case ImportLoading():
        break; // 使用者可能按取消
      case ImportIdle() || ImportFailed():
        _followed = null;
        _session++;
        state = const ThumbsNone();
        _enqueue(() async {
          final warning = await _retire();
          if (warning != null) debugPrint(warning);
        });
    }
  }

  void _enqueue(Future<void> Function() task) {
    _queue = _queue.then((_) => task()).catchError((Object e, StackTrace s) {
      debugPrint('縮圖工作排程出錯：$e\n$s');
    });
  }

  bool _isCurrent(int session) => ref.mounted && session == _session;

  Future<void> _start(int session, ThumbsActive active, String? warning) async {
    if (!_isCurrent(session)) {
      if (warning != null) debugPrint(warning);
      return;
    }
    var shown = active._with(warning: warning);
    state = shown;

    final _Work work;
    try {
      work = _Work(await _store.open(active.path));
    } catch (e, stack) {
      if (!_isCurrent(session)) return;
      state = shown._with(error: _describe(e, stack));
      return;
    }
    _work = work;
    // 開資料夾的時候又換影片了：下一個排隊的工作會把它清掉
    if (!_isCurrent(session)) return;

    for (final w in work.place.warnings) {
      shown = shown._with(warning: w);
    }
    final cached = work.place.fine;
    if (cached != null) {
      state = shown._with(set: cached);
      return;
    }
    state = shown;

    final ThumbJob job;
    try {
      job = ref.read(thumbStarterProvider)(
        videoPath: active.path,
        videoLength: active.videoLength,
        directory: work.place.directory,
      );
    } catch (e, stack) {
      state = shown._with(error: _describe(e, stack));
      return;
    }
    work.job = job;
    if (_paused) unawaited(_pauseJob(session, job));
    final coarse = _receive(session, job.coarse);
    final fine = _receive(session, job.fine);
    work.settled = Future.wait([coarse, fine]).then((sets) async {
      final [c, f] = sets;
      if (c == null || f == null || !_isCurrent(session)) return;
      try {
        await _store.markComplete(work.place, coarse: c, fine: f);
      } catch (e, stack) {
        _show(session, warning: _describe(e, stack));
      }
    });
  }

  /// 等一段做完並顯示；失敗或取消回傳 null。
  Future<ThumbSet?> _receive(int session, Future<ThumbSet> stage) async {
    try {
      final set = await stage;
      _show(session, set: set);
      return set;
    } on ThumbnailCancelledException catch (e) {
      if (e.cancelErrors.isNotEmpty) debugPrint('$e');
      return null;
    } catch (e, stack) {
      _show(session, error: _describe(e, stack));
      return null;
    }
  }

  void _show(int session, {ThumbSet? set, String? error, String? warning}) {
    if (!_isCurrent(session)) return;
    final current = state;
    if (current is! ThumbsActive) return;
    state = current._with(set: set, error: error, warning: warning);
  }

  /// 停掉並清掉目前的工作；清不掉回傳完整錯誤。
  Future<String?> _retire() async {
    final old = _work;
    _work = null;
    if (old == null) return null;
    final job = old.job;
    if (job != null) await _cancel(job);
    await old.settled;
    return _store.discard(old.place);
  }

  static Future<void> _cancel(ThumbJob job) async {
    try {
      await job.cancel();
    } catch (e, stack) {
      debugPrint('停止縮圖工作失敗：$e\n$stack');
    }
  }

  /// 自己丟的例外訊息已經完整；其他的附上 stack trace。
  static String _describe(Object e, StackTrace stack) =>
      e is ThumbnailException || e is ThumbStoreException
      ? '$e'
      : '做縮圖時發生非預期錯誤\n$e\n$stack';
}
