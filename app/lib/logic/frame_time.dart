/// 剪點的時間單位：1 格 = 1/60 秒。
const int framesPerSecond = 60;

/// 秒數換成最近的格數；剛好在兩格中間時往上進位。
int secondsToFrame(double seconds) {
  if (!seconds.isFinite) {
    throw ArgumentError.value(seconds, 'seconds', '秒數必須是有限的數字');
  }
  return (seconds * framesPerSecond).round();
}

/// 格數換成秒數。
double frameToSeconds(int frame) => frame / framesPerSecond;

/// 影片長度裡有幾個完整的格子（往下取，不超過影片）。
int videoLengthInFrames(Duration duration) =>
    duration.inMicroseconds * framesPerSecond ~/ Duration.microsecondsPerSecond;
