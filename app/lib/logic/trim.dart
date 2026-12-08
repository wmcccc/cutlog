/// 按「設為開頭」「設為結尾」時，怎麼算出新的剪點。
library;

import 'clip.dart';
import 'frame_time.dart';

/// 設剪點的結果。
sealed class TrimResult {
  const TrimResult();
}

/// 剪點換新的了。
class TrimChanged extends TrimResult {
  const TrimChanged(this.clip, {this.alignedToVideoEnd = false});

  final Clip clip;

  /// 位置超過影片最後一格，已經對齊回最後一格。
  final bool alignedToVideoEnd;
}

/// 不能這樣設；剪點不變。
class TrimRejected extends TrimResult {
  const TrimRejected(this.message);

  final String message;
}

/// 整支影片當一段。
Clip fullClip(String file, {required int videoLength}) {
  final clip = Clip(file: file, start: 0, end: videoLength);
  validateClip(clip, videoLength: videoLength);
  return clip;
}

/// 格數換成播放器用的時間。
Duration frameToDuration(int frame) => Duration(
  microseconds: (frameToSeconds(frame) * Duration.microsecondsPerSecond)
      .round(),
);

TrimResult setTrimStart(
  Clip clip,
  Duration position, {
  required int videoLength,
}) => _set(clip, position, videoLength: videoLength, isStart: true);

TrimResult setTrimEnd(
  Clip clip,
  Duration position, {
  required int videoLength,
}) => _set(clip, position, videoLength: videoLength, isStart: false);

TrimResult _set(
  Clip clip,
  Duration position, {
  required int videoLength,
  required bool isStart,
}) {
  validateClip(clip, videoLength: videoLength);
  if (position.isNegative) {
    throw ArgumentError.value(position, 'position', '播放位置不能是負的');
  }
  var frame = secondsToFrame(
    position.inMicroseconds / Duration.microsecondsPerSecond,
  );
  final aligned = frame > videoLength;
  if (aligned) frame = videoLength;

  final start = isStart ? frame : clip.start;
  final end = isStart ? clip.end : frame;
  if (start >= end) {
    return TrimRejected(
      '開頭要在結尾之前（開頭 ${_seconds(start)} 秒，結尾 ${_seconds(end)} 秒），剪點沒有改',
    );
  }
  return TrimChanged(
    Clip(file: clip.file, start: start, end: end),
    alignedToVideoEnd: aligned,
  );
}

String _seconds(int frame) => frameToSeconds(frame).toStringAsFixed(3);
