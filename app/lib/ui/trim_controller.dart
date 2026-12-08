import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/timeline_store.dart';
import '../logic/clip.dart';
import '../logic/trim.dart';
import '../media/video_keeper.dart';
import 'import_controller.dart';

/// 剪點的狀態。
sealed class TrimState {
  const TrimState();
}

/// 沒有影片。
class TrimNone extends TrimState {
  const TrimNone();
}

/// 目前這支影片的剪點。
class TrimReady extends TrimState {
  const TrimReady({
    required this.clip,
    required this.videoLength,
    this.message,
    this.saveError,
    this.warning,
  });

  final Clip clip;

  /// 影片有幾格（以 ffprobe 為準）。
  final int videoLength;

  /// 剛剛按按鈕的提示（被拒絕的原因、已對齊結尾）。
  final String? message;

  /// 剪點還沒存進資料庫的完整錯誤。
  final String? saveError;

  /// 不影響剪輯的問題（舊影片刪不掉）。
  final String? warning;

  String get path => clip.file;
}

final trimControllerProvider = NotifierProvider<TrimController, TrimState>(
  TrimController.new,
);

/// 管目前的剪點，每次改都存進資料庫。
class TrimController extends Notifier<TrimState> {
  ImportLoaded? _followed;

  /// 存檔排隊，後面的不會插到前面。
  Future<void> _queue = Future.value();

  /// 每要求存一次加 1；只有最新那次的結果顯示在畫面上。
  int _latest = 0;

  /// 資料庫裡目前指著的影片。
  String? _savedFile;

  @override
  TrimState build() {
    ref.listen<ImportState>(importControllerProvider, (_, next) {
      _follow(next);
    });
    final current = ref.read(importControllerProvider);
    if (current is! ImportLoaded) return const TrimNone();
    _followed = current;
    final ready = _readyFor(current);
    // build 裡不能改 state，存檔排到之後
    if (current.restored == null) {
      scheduleMicrotask(() {
        if (ref.mounted) unawaited(_save(ready.clip));
      });
    }
    return ready;
  }

  TrimReady _readyFor(ImportLoaded loaded) {
    final length = loaded.info.lengthInFrames;
    final restored = loaded.restored;
    if (restored != null) _savedFile = restored.file;
    return TrimReady(
      clip: restored ?? fullClip(loaded.path, videoLength: length),
      videoLength: length,
    );
  }

  void _follow(ImportState next) {
    switch (next) {
      case ImportLoaded():
        if (identical(next, _followed)) return;
        _followed = next;
        final ready = _readyFor(next);
        state = ready;
        if (next.restored == null) unawaited(_save(ready.clip));
      case ImportLoading():
        break; // 使用者可能按取消
      case ImportIdle() || ImportFailed():
        _followed = null;
        state = const TrimNone();
    }
  }

  /// 把開頭設在 [position]。回傳的 Future 在存檔結束後完成。
  Future<void> setStart(Duration position) => _apply(position, setTrimStart);

  Future<void> setEnd(Duration position) => _apply(position, setTrimEnd);

  Future<void> _apply(
    Duration position,
    TrimResult Function(Clip, Duration, {required int videoLength}) change,
  ) {
    final current = state;
    if (current is! TrimReady) return Future.value();
    final result = change(
      current.clip,
      position,
      videoLength: current.videoLength,
    );
    switch (result) {
      case TrimRejected(:final message):
        state = TrimReady(
          clip: current.clip,
          videoLength: current.videoLength,
          message: message,
          saveError: current.saveError,
          warning: current.warning,
        );
        return Future.value();
      case TrimChanged(:final clip, :final alignedToVideoEnd):
        state = TrimReady(
          clip: clip,
          videoLength: current.videoLength,
          message: alignedToVideoEnd ? '已對齊影片結尾' : null,
          saveError: current.saveError,
          warning: current.warning,
        );
        return _save(clip);
    }
  }

  Future<void> _save(Clip clip) {
    final number = ++_latest;
    // 要在這裡就拿好：排到的時候畫面可能已經關了，不能再 read
    final TimelineStore store;
    final VideoKeeper keeper;
    try {
      store = ref.read(timelineStoreProvider);
      keeper = ref.read(videoKeeperProvider);
    } catch (e, stack) {
      // 這時 state 可能還沒設好，等一下再寫
      return Future.microtask(
        () => _show(number, clip, saveError: _notSaved(e, stack)),
      );
    }
    return _queue = _queue.then((_) async {
      try {
        await store.save([clip]);
      } catch (e, stack) {
        _show(number, clip, saveError: _notSaved(e, stack));
        return;
      }
      // 新的存好了，舊影片才可以放掉
      final old = _savedFile;
      _savedFile = clip.file;
      String? problem;
      // 使用者可能在存檔排隊時又選回舊的那支：正在用的不能放掉
      if (old != null && old != clip.file && old != _followed?.path) {
        try {
          problem = await keeper.release(old);
        } catch (e, stack) {
          problem = '放掉舊影片失敗：$old\n$e\n$stack';
        }
      }
      _show(number, clip, saved: true, warning: problem);
    });
  }

  static String _notSaved(Object e, StackTrace stack) =>
      '剪點還沒存（下次改剪點時會再試）\n$e\n$stack';

  /// 把存檔結果寫到畫面上；已經有更新的存檔、或換了影片就不動。
  void _show(
    int number,
    Clip clip, {
    bool saved = false,
    String? saveError,
    String? warning,
  }) {
    if (!ref.mounted) return;
    final current = state;
    if (current is! TrimReady || current.path != clip.file) return;
    if (number != _latest && warning == null) return;
    state = TrimReady(
      clip: current.clip,
      videoLength: current.videoLength,
      message: current.message,
      saveError: number != _latest
          ? current.saveError
          : saved
          ? null
          : saveError,
      warning: warning ?? current.warning,
    );
  }
}
