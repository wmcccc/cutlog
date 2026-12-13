import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../logic/video_source.dart';

/// 放大倍數的編碼：傳給外掛的音量 ≥ 10 表示「放大 (值 − 10) 倍」。
const double gainCodeOffset = 10;

/// 播放器目前的樣子。
@immutable
class PreviewStatus {
  const PreviewStatus({
    required this.position,
    required this.duration,
    required this.isPlaying,
    required this.width,
    required this.height,
    this.error,
    this.completed = false,
  });

  /// 播放器說播到影片底了。這時 [PreviewPlayer.currentPosition] 可能比 [duration]
  /// 少一點（POCO F7 Pro 量到 1ms），不能只靠位置判斷。
  final bool completed;

  final Duration position;
  final Duration duration;
  final bool isPlaying;

  /// 播放器回報的畫面寬高（0 表示不知道）。
  final double width;
  final double height;

  /// 播放器回報的錯誤；沒有就是 null。
  final String? error;
}

/// 預覽用的播放器。UI 只透過這個介面操作，測試時換成假的。
abstract class PreviewPlayer implements Listenable {
  /// 開啟影片；失敗就丟例外（訊息要完整）。
  Future<void> open();

  PreviewStatus get status;

  Future<void> play();
  Future<void> pause();
  Future<void> seekTo(Duration position);

  /// 0（靜音）到 1。
  Future<void> setVolume(double volume);

  /// 播放速度（1 = 原速，音調不變）。
  Future<void> setSpeed(double speed);

  /// 放大倍數，1～2（跟 [setVolume] 的 0～1 分開；放大約 0.45 秒後才聽得到，
  /// 所以要在這一段開始播之前設好）。
  Future<void> setGain(double gain);

  /// 現在問到的播放位置（[status] 的位置更新得比較慢，接縫要用這個）。
  Future<Duration> currentPosition();

  /// 畫面。只能在 [open] 成功後呼叫。
  Widget buildView();

  Future<void> close();
}

/// 依影片位置建立播放器。
typedef PreviewPlayerFactory = PreviewPlayer Function(String source);

/// 依影片位置的寫法，選對應的開法。
VideoPlayerController videoControllerFor(
  String source, {
  bool mixWithOthers = false,
}) {
  // 背景時暫停、回來不自動播，由 UI 自己處理；
  // 套件預設會在回到 app 時自動繼續播。
  final options = VideoPlayerOptions(
    allowBackgroundPlayback: true,
    mixWithOthers: mixWithOthers,
  );
  return isContentUri(source)
      ? VideoPlayerController.contentUri(
          Uri.parse(source),
          videoPlayerOptions: options,
        )
      : VideoPlayerController.file(File(source), videoPlayerOptions: options);
}

/// 用 `video_player`（2.14.1）播放。
class VideoPlayerPreview extends ChangeNotifier implements PreviewPlayer {
  VideoPlayerPreview(String source, {bool mixWithOthers = false})
    : _controller = videoControllerFor(source, mixWithOthers: mixWithOthers) {
    _controller.addListener(notifyListeners);
  }

  final VideoPlayerController _controller;

  @override
  Future<void> open() => _controller.initialize();

  @override
  PreviewStatus get status {
    final v = _controller.value;
    return PreviewStatus(
      position: v.position,
      duration: v.duration,
      isPlaying: v.isPlaying,
      width: v.size.width,
      height: v.size.height,
      error: v.hasError ? v.errorDescription : null,
      completed: v.isCompleted,
    );
  }

  @override
  Future<void> play() => _controller.play();

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> seekTo(Duration position) => _controller.seekTo(position);

  @override
  Future<void> setVolume(double volume) => _controller.setVolume(volume);

  @override
  Future<void> setSpeed(double speed) => _controller.setPlaybackSpeed(speed);

  /// 套件把音量夾在 0～1；我們維護的 `video_player_android` 複製版把 10 以上的值
  /// 當成放大倍數（10＋倍數），見 `packages/video_player_android/CUTLOG_CHANGES.md`。
  @override
  Future<void> setGain(double gain) => VideoPlayerPlatform.instance.setVolume(
    // ignore: invalid_use_of_visible_for_testing_member
    _controller.playerId,
    gainCodeOffset + gain,
  );

  @override
  Future<Duration> currentPosition() async =>
      await _controller.position ?? _controller.value.position;

  @override
  Widget buildView() => VideoPlayer(_controller);

  @override
  Future<void> close() async {
    _controller.removeListener(notifyListeners);
    await _controller.dispose();
    dispose();
  }
}
