/// 整支影片當一段、格數換成播放器用的時間。
library;

import 'clip.dart';
import 'frame_time.dart';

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
