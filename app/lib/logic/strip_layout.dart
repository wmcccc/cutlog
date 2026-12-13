/// 長條時間軸上「第幾格」和「水平位置」怎麼換算。
library;

import 'dart:math';

import 'clip.dart';

/// 1 格畫 1 點（1 秒 = 60 點）。
const double pointsPerFrame = 1;

/// 再短的片段也要看得到、點得到。
const double minClipWidth = 24;

class StripLayout {
  StripLayout(List<Clip> clips) {
    var x = 0.0;
    var frame = 0;
    for (final clip in clips) {
      final frames = clip.end <= clip.start ? 0 : clipFrames(clip);
      _frames.add(frames);
      _starts.add(x);
      _startFrames.add(frame);
      x += max(minClipWidth, frames * pointsPerFrame);
      frame += frames;
    }
    width = x;
    totalFrames = frame;
  }

  final _frames = <int>[];
  final _starts = <double>[];
  final _startFrames = <int>[];
  late final double width;
  late final int totalFrames;

  double startOf(int index) => _starts[index];

  double widthOf(int index) =>
      (index + 1 < _starts.length ? _starts[index + 1] : width) -
      _starts[index];

  /// 第 [frame] 格畫在哪。接縫上算下一段的開頭。
  double offsetOf(int frame) {
    if (_frames.isEmpty || frame <= 0) return 0;
    if (frame >= totalFrames) return width;
    var i = _frames.length - 1;
    while (_startFrames[i] > frame || _frames[i] == 0) {
      i--;
    }
    return _starts[i] + (frame - _startFrames[i]) * widthOf(i) / _frames[i];
  }

  /// 水平位置 [offset] 是第幾格。
  int frameAt(double offset) {
    if (_frames.isEmpty || offset <= 0) return 0;
    if (offset >= width) return totalFrames;
    var i = _starts.length - 1;
    while (_starts[i] > offset) {
      i--;
    }
    return _startFrames[i] +
        ((offset - _starts[i]) * _frames[i] / widthOf(i)).round();
  }
}
