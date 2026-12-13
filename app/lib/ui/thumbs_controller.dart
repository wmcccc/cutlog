import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/thumb_index.dart';
import '../media/app_directory.dart';
import '../media/thumb_store.dart';
import '../media/thumbnailer.dart';
import '../media/video_info.dart';
import 'gif_previews.dart';
import 'import_controller.dart';
import 'timeline_controller.dart';

/// 一支影片的縮圖。[set] 是 null 且沒有錯誤，代表還在準備。
class ThumbsActive {
  const ThumbsActive({
    required this.path,
    this.videoLength = Duration.zero,
    this.set,
    this.errors = const [],
    this.warnings = const [],
  });

  final String path;

  /// 還沒讀到長度時是 0（那時一定還沒有 [set]）。
  final Duration videoLength;

  /// 目前能用的最好一組。
  final ThumbSet? set;

  /// 縮圖做失敗的完整錯誤。
  final List<String> errors;

  /// 不影響縮圖使用的問題（清不掉舊檔、寫不了紀錄等）。
  final List<String> warnings;

  /// 不用再做了：做齊了，或做失敗了。
  bool get settled => set?.stage == ThumbStage.fine || errors.isNotEmpty;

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

  ThumbsActive _with({
    Duration? videoLength,
    ThumbSet? set,
    String? error,
    String? warning,
  }) => ThumbsActive(
    path: path,
    videoLength: videoLength ?? this.videoLength,
    set: set ?? this.set,
    errors: _add(errors, error),
    warnings: _add(warnings, warning),
  );

  static List<String> _add(List<String> list, String? item) =>
      item == null || list.contains(item) ? list : [...list, item];
}

/// 所有影片的縮圖。
class ThumbsState {
  const ThumbsState([this.videos = const {}, this.warnings = const []]);

  /// 影片位置 → 它的縮圖。還沒輪到的不在裡面。
  final Map<String, ThumbsActive> videos;

  /// 不屬於某一支影片的問題（清不掉沒用到的縮圖）。
  final List<String> warnings;

  ThumbsActive? operator [](String path) => videos[path];
}

/// 開始做縮圖的方法（測試時換成假的）。
typedef ThumbStarter = ThumbJob Function({
  required String videoPath,
  required Duration videoLength,
  required String directory,
});

/// 包一層縮圖啟動器：GIF 的縮圖從預覽小檔抽（透明處是黑的，跟預覽、匯出一致），
/// 資料夾和長度照原本的（縮圖仍算在 GIF 原檔名下）。
ThumbStarter withGifPreviews(
  ThumbStarter start,
  Map<String, String> Function() index,
) =>
    ({required videoPath, required videoLength, required directory}) => start(
      videoPath: index()[videoPath] ?? videoPath,
      videoLength: videoLength,
      directory: directory,
    );

final thumbStarterProvider = Provider<ThumbStarter>(
  (ref) => withGifPreviews(
    Thumbnailer(ref.read(mediaRunnerProvider)).start,
    () => ref.read(gifPreviewsProvider),
  ),
);

/// 縮圖放 app 正式資料夾（實驗 R2 定案方法 2）。
final thumbStoreProvider = Provider<ThumbStore>(
  (ref) => CachedThumbStore(
    appSupportDirectory,
    contentStat: ref.watch(contentVideosProvider).stat,
  ),
);

/// 只在剪輯頁開著時做（沒人看就停掉，不跟相機搶）。
final thumbsControllerProvider =
    NotifierProvider.autoDispose<ThumbsController, ThumbsState>(
      ThumbsController.new,
    );

/// 正在做的那一支。
class _Work {
  _Work(this.path);

  final String path;
  ThumbJob? job;

  /// 被換掉了：結果不要了。
  bool cancelled = false;
}

/// 時間軸上每支影片都做縮圖，一次一支：打開的那段優先，再來是離播放線近的。
/// 做好的留著；時間軸沒用到的才刪。
class ThumbsController extends Notifier<ThumbsState> {
  late ThumbStore _store;
  _Work? _work;
  bool _running = false;

  /// 播放線在第幾段。
  int _focus = 0;

  /// 打開中的那一段（單段畫面）。
  ImportLoaded? _opened;

  List<String> _paths = const [];
  bool _needsPrune = false;

  /// 匯出中：之後才開始的工作也要是暫停的。
  bool _paused = false;

  @override
  ThumbsState build() {
    _store = ref.watch(thumbStoreProvider);
    ref.listen<ImportState>(importControllerProvider, (_, next) {
      _follow(next);
    });
    ref.listen<TimelineState>(timelineControllerProvider, (_, next) {
      _useTimeline(next);
    });
    ref.onDispose(() {
      _stopWork();
    });
    scheduleMicrotask(() {
      if (!ref.mounted) return;
      _useTimeline(ref.read(timelineControllerProvider));
      _follow(ref.read(importControllerProvider));
    });
    return const ThumbsState();
  }

  /// 播放線移到第 [index] 段了。只影響接下來先做哪一支，不打斷正在做的。
  void focus(int index) => _focus = index;

  /// 暫停第二段縮圖（匯出時不搶 CPU）；停不掉會顯示在警告。
  Future<void> pause() async {
    _paused = true;
    final work = _work;
    if (work?.job != null) await _pauseJob(work!);
  }

  void resume() {
    _paused = false;
    _work?.job?.resume();
  }

  Future<void> _pauseJob(_Work work) async {
    try {
      await work.job!.pause();
    } catch (e, stack) {
      _update(work, warning: _describe(e, stack));
    }
  }

  void _useTimeline(TimelineState timeline) {
    // 讀不懂時間軸時不知道哪些還在用，什麼都不要動
    if (!timeline.ready) return;
    final paths = [
      for (final clip in timeline.clips)
        if (!clip.isStill) clip.file,
    ];
    if (listEquals(paths, _paths) && _paths.isNotEmpty) return;
    _paths = paths;
    _needsPrune = true;
    final work = _work;
    if (work != null && !paths.contains(work.path)) _stopWork();
    // 刪掉的段復原回來不用重做：復原紀錄裡的也留著
    final used = {...paths, ..._undoable()};
    if (state.videos.keys.any((path) => !used.contains(path))) {
      state = ThumbsState({
        for (final entry in state.videos.entries)
          if (used.contains(entry.key)) entry.key: entry.value,
      }, state.warnings);
    }
    _wake();
  }

  Set<String> _undoable() =>
      ref.read(timelineControllerProvider.notifier).filesInHistory;

  void _follow(ImportState next) {
    if (next is! ImportLoaded) {
      if (next is! ImportLoading) _opened = null;
      return;
    }
    // 靜止段沒有影片可做拖動縮圖
    if (next.clip.isStill) {
      _opened = null;
      return;
    }
    if (identical(next, _opened)) return;
    _opened = next;
    final path = next.path;
    final entry = state[path];
    // 上次失敗的，再打開時重試一次
    if (entry != null && entry.errors.isNotEmpty) _put(path, null);
    if (state[path]?.settled ?? false) return;
    if (_work != null && _work!.path != path) _stopWork();
    _wake();
  }

  /// 停掉正在做的（之後輪到它會重做）。
  void _stopWork() {
    final work = _work;
    if (work == null) return;
    work.cancelled = true;
    _work = null;
    final job = work.job;
    if (job != null) unawaited(_cancel(job));
  }

  static Future<void> _cancel(ThumbJob job) async {
    try {
      await job.cancel();
    } catch (e, stack) {
      debugPrint('停止縮圖工作失敗：$e\n$stack');
    }
  }

  /// 下一支要做的。
  String? _pick() {
    bool todo(String path) => !(state[path]?.settled ?? false);
    final opened = _opened?.path;
    if (opened != null && todo(opened)) return opened;
    for (var distance = 0; distance < _paths.length + _focus; distance++) {
      for (final i in [_focus + distance, _focus - distance]) {
        if (i >= 0 && i < _paths.length && todo(_paths[i])) return _paths[i];
      }
    }
    return null;
  }

  void _wake() {
    if (_running) return;
    _running = true;
    unawaited(() async {
      try {
        // 同一輪裡時間軸和打開的段都更新完才挑
        await null;
        while (ref.mounted) {
          if (_needsPrune) await _prune();
          if (!ref.mounted) return;
          final path = _pick();
          if (path == null) return;
          final work = _work = _Work(path);
          await _make(work);
          if (identical(_work, work)) _work = null;
        }
      } catch (e, stack) {
        debugPrint('縮圖工作排程出錯：$e\n$stack');
      } finally {
        _running = false;
      }
    }());
  }

  Future<void> _prune() async {
    _needsPrune = false;
    try {
      final opened = _opened?.path;
      final problems = await _store.prune({..._paths, ..._undoable(), ?opened});
      if (problems.isEmpty || !ref.mounted) return;
      state = ThumbsState(state.videos, [...state.warnings, ...problems]);
    } catch (e, stack) {
      if (!ref.mounted) return;
      state = ThumbsState(state.videos, [
        ...state.warnings,
        _describe(e, stack),
      ]);
    }
  }

  Future<void> _make(_Work work) async {
    bool stopped() => work.cancelled || !ref.mounted;
    final path = work.path;
    _put(path, ThumbsActive(path: path));
    try {
      final opened = _opened;
      final info = opened != null && opened.path == path
          ? opened.info ??
                await readVideoInfo(ref.read(mediaRunnerProvider), path)
          : await readVideoInfo(ref.read(mediaRunnerProvider), path);
      if (stopped()) return;
      final length = Duration(
        microseconds: (info.videoSeconds * Duration.microsecondsPerSecond)
            .round(),
      );
      _update(work, videoLength: length);

      final place = await _store.open(path);
      if (stopped()) return;
      for (final warning in place.warnings) {
        _update(work, warning: warning);
      }
      final cached = place.fine;
      if (cached != null) {
        _update(work, set: cached);
        return;
      }

      final job = work.job = ref.read(thumbStarterProvider)(
        videoPath: path,
        videoLength: length,
        directory: place.directory,
      );
      if (_paused) unawaited(_pauseJob(work));
      final [coarse, fine] = await Future.wait([
        _receive(work, job.coarse),
        _receive(work, job.fine),
      ]);
      if (stopped()) return;
      if (coarse != null && fine != null) {
        try {
          await _store.markComplete(place, coarse: coarse, fine: fine);
        } catch (e, stack) {
          _update(work, warning: _describe(e, stack));
        }
      } else if (!(state[path]?.settled ?? false)) {
        // 沒人叫停卻沒做完：記下來，免得一直重做
        _update(work, error: '縮圖沒有做完：$path');
      }
    } on MediaProbeException catch (e) {
      _update(work, error: e.message);
    } catch (e, stack) {
      _update(work, error: _describe(e, stack));
    }
  }

  /// 等一段做完並顯示；失敗或取消回傳 null。
  Future<ThumbSet?> _receive(_Work work, Future<ThumbSet> stage) async {
    try {
      final set = await stage;
      _update(work, set: set);
      return set;
    } on ThumbnailCancelledException catch (e) {
      if (e.cancelErrors.isNotEmpty) debugPrint('$e');
      return null;
    } catch (e, stack) {
      _update(work, error: _describe(e, stack));
      return null;
    }
  }

  void _put(String path, ThumbsActive? entry) {
    state = ThumbsState({
      for (final e in state.videos.entries)
        if (e.key != path) e.key: e.value,
      path: ?entry,
    }, state.warnings);
  }

  void _update(
    _Work work, {
    Duration? videoLength,
    ThumbSet? set,
    String? error,
    String? warning,
  }) {
    if (work.cancelled || !ref.mounted) return;
    final entry = state[work.path];
    if (entry == null) return;
    _put(
      work.path,
      entry._with(
        videoLength: videoLength,
        set: set,
        error: error,
        warning: warning,
      ),
    );
  }

  /// 自己丟的例外訊息已經完整；其他的附上 stack trace。
  static String _describe(Object e, StackTrace stack) =>
      e is ThumbnailException || e is ThumbStoreException
      ? '$e'
      : '做縮圖時發生非預期錯誤\n$e\n$stack';
}
