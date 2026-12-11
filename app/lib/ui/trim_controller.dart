import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/trim.dart';
import 'import_controller.dart';
import 'timeline_controller.dart';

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
    required this.index,
    this.message,
    this.saveError,
    this.warning,
  });

  final Clip clip;

  /// 這是時間軸上第幾段（從 0 開始）；剪點只存回這一段。
  final int index;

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

/// 管目前打開那一段的剪點，每次改都只存回時間軸上那一段。
class TrimController extends Notifier<TrimState> {
  ImportLoaded? _followed;

  /// 存檔排隊，後面的不會插到前面。
  Future<void> _queue = Future.value();

  /// 每要求存一次加 1；只有最新那次的結果顯示在畫面上。
  int _latest = 0;

  /// 目前排著的存檔都做完。
  Future<void> get saved => _queue;

  @override
  TrimState build() {
    ref.listen<ImportState>(importControllerProvider, (_, next) {
      _follow(next);
    });
    final current = ref.read(importControllerProvider);
    if (current is! ImportLoaded) return const TrimNone();
    _followed = current;
    return _readyFor(current);
  }

  TrimReady _readyFor(ImportLoaded loaded) => TrimReady(
    clip: loaded.clip,
    videoLength: loaded.info.lengthInFrames,
    index: loaded.index,
  );

  void _follow(ImportState next) {
    switch (next) {
      case ImportLoaded():
        if (identical(next, _followed)) return;
        _followed = next;
        state = _readyFor(next);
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
          index: current.index,
          message: message,
          saveError: current.saveError,
          warning: current.warning,
        );
        return Future.value();
      case TrimChanged(:final clip, :final alignedToVideoEnd):
        state = TrimReady(
          clip: clip,
          videoLength: current.videoLength,
          index: current.index,
          message: alignedToVideoEnd ? '已對齊影片結尾' : null,
          saveError: current.saveError,
          warning: current.warning,
        );
        return _save(current.index, clip);
    }
  }

  Future<void> _save(int index, Clip clip) {
    final number = ++_latest;
    // 要在這裡就拿好：排到的時候畫面可能已經關了，不能再 read
    final TimelineController timeline;
    try {
      timeline = ref.read(timelineControllerProvider.notifier);
    } catch (e, stack) {
      return Future.microtask(
        () => _show(number, index, clip, saveError: _notSaved(e, stack)),
      );
    }
    return _queue = _queue.then((_) async {
      try {
        await timeline.replaceAt(index, clip);
      } catch (e, stack) {
        _show(number, index, clip, saveError: _notSaved(e, stack));
        return;
      }
      _show(number, index, clip, saved: true);
    });
  }

  static String _notSaved(Object e, StackTrace stack) =>
      '剪點還沒存（下次改剪點時會再試）\n$e\n$stack';

  /// 把存檔結果寫到畫面上；已經有更新的存檔、或換了一段就不動。
  void _show(
    int number,
    int index,
    Clip clip, {
    bool saved = false,
    String? saveError,
  }) {
    if (!ref.mounted) return;
    final current = state;
    if (current is! TrimReady ||
        current.index != index ||
        current.path != clip.file) {
      return;
    }
    if (number != _latest) return;
    state = TrimReady(
      clip: current.clip,
      videoLength: current.videoLength,
      index: current.index,
      message: current.message,
      saveError: saved ? null : saveError,
      warning: current.warning,
    );
  }
}
