import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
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
    required this.index,
  });

  final Clip clip;

  /// 這是時間軸上第幾段（從 0 開始）；剪點只存回這一段。
  final int index;

  /// 影片有幾格（以 ffprobe 為準）。
  final int videoLength;

  String get path => clip.file;
}

final trimControllerProvider = NotifierProvider<TrimController, TrimState>(
  TrimController.new,
);

/// 目前打開那一段的剪點（唯讀；剪頭尾用分割和刪除，見 `EditController`）。
class TrimController extends Notifier<TrimState> {
  ImportLoaded? _followed;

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
    // 黑白、照片沒有原片長度：剪點結尾就是它的上限
    videoLength: loaded.info?.lengthInFrames ?? loaded.clip.end,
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
}
