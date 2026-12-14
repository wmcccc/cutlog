/// 把時間軸上的多段接成一長條。位置一律是 1/60 秒的格數。
library;

import 'clip.dart';

class Sequence {
  Sequence(List<Clip> clips) : clips = List.unmodifiable(clips) {
    var total = 0;
    for (final clip in clips) {
      _starts.add(total);
      total += clipFrames(clip);
    }
    totalFrames = total;
  }

  final List<Clip> clips;
  final _starts = <int>[];
  late final int totalFrames;

  /// 第 [index] 段從整條的第幾格開始。
  int startOf(int index) => _starts[index];

  /// 整條的第 [frame] 格在哪一段、原片第幾格。剛好在接縫上算下一段。
  /// 超過結尾時停在最後一段的剪點結尾。
  ({int index, int sourceFrame}) locate(int frame) {
    if (clips.isEmpty) throw StateError('時間軸沒有片段');
    if (frame >= totalFrames) {
      return (index: clips.length - 1, sourceFrame: clips.last.end);
    }
    final clamped = frame < 0 ? 0 : frame;
    var index = clips.length - 1;
    while (_starts[index] > clamped) {
      index--;
    }
    final clip = clips[index];
    final source = clip.start + sourceOffset(clip, clamped - _starts[index]);
    return (
      index: index,
      // 變速的段四捨五入後可能碰到結尾，那一格不算
      sourceFrame: source < clip.end ? source : clip.end - 1,
    );
  }

  /// 第 [index] 段的原片第 [sourceFrame] 格，在整條的第幾格。
  int globalOf(int index, int sourceFrame) {
    final clip = clips[index];
    return _starts[index] +
        timelineOffset(
          clip,
          sourceFrame.clamp(clip.start, clip.end) - clip.start,
        );
  }
}
