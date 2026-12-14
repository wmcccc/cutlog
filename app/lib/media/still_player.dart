import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'preview_player.dart';

/// 預覽要顯示的一張圖：檔案路徑，和轉正後的寬高。
class StillImage {
  const StillImage(this.path, this.width, this.height);

  final String path;
  final int width;
  final int height;
}

/// 靜止段（黑、白、照片、定格）的「播放器」：不會動，只負責畫面；
/// 時間用自己的時鐘走（位置從 0 到 [duration]），讓單段預覽的滑桿、播放、
/// 分割跟影片一樣用。整條預覽的時間由 `SequencePlayer` 的時鐘走，不用這個。
class StillPlayer extends ChangeNotifier implements PreviewPlayer {
  /// 純色畫面：沒有大小（畫面比例看別段，見 `SequencePlayer.canvasAspect`）。
  StillPlayer.solid(
    Color color, {
    this.duration = Duration.zero,
    Duration Function()? clock,
  }) : _color = color,
       _load = null,
       _clock = clock ?? _stopwatch();

  /// 一張圖；[load] 做出圖檔和大小，失敗就丟例外（open 時丟給預覽顯示）。
  StillPlayer.image(
    Future<StillImage> Function() load, {
    this.duration = Duration.zero,
    Duration Function()? clock,
  }) : _color = null,
       _load = load,
       _clock = clock ?? _stopwatch();

  /// 這個「影片」的總長：靜止段剪點結尾那一格的時間。
  final Duration duration;

  final Color? _color;
  final Future<StillImage> Function()? _load;
  final Duration Function() _clock;
  StillImage? _image;

  Duration _from = Duration.zero;
  Duration? _playingSince;
  Timer? _timer;

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  Duration get _position {
    final since = _playingSince;
    final moved = since == null ? _from : _from + (_clock() - since);
    return moved > duration ? duration : moved;
  }

  @override
  Future<void> open() async {
    _image = await _load?.call();
  }

  @override
  PreviewStatus get status {
    final position = _position;
    if (_playingSince != null && position >= duration) _stopPlaying(position);
    return PreviewStatus(
      position: position,
      duration: duration,
      isPlaying: _playingSince != null,
      width: _image?.width.toDouble() ?? 0,
      height: _image?.height.toDouble() ?? 0,
      completed: position >= duration && duration > Duration.zero,
    );
  }

  void _stopPlaying(Duration at) {
    _from = at;
    _playingSince = null;
    _timer?.cancel();
    _timer = null;
  }

  @override
  Future<void> play() async {
    if (_playingSince != null) return;
    _from = _position;
    _playingSince = _clock();
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      status; // 到結尾時順便停下來
      notifyListeners();
    });
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    if (_playingSince == null) return;
    _stopPlaying(_position);
    notifyListeners();
  }

  @override
  Future<void> seekTo(Duration position) async {
    final wasPlaying = _playingSince != null;
    _from = position < Duration.zero
        ? Duration.zero
        : (position > duration ? duration : position);
    if (wasPlaying) _playingSince = _clock();
    notifyListeners();
  }

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> setGain(double gain) async {}

  @override
  Future<Duration> currentPosition() async => _position;

  @override
  Widget buildView() {
    final color = _color;
    if (color != null) return ColoredBox(color: color);
    final image = _image;
    if (image == null) {
      throw StateError('靜止畫面還沒打開就要畫');
    }
    return Image.file(
      File(image.path),
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) =>
          ErrorWidget('預覽圖讀不到：${image.path}\n$error'),
    );
  }

  @override
  Future<void> close() async {
    _timer?.cancel();
    _timer = null;
    _playingSince = null;
  }
}
