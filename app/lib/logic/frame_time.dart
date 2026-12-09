/// 剪點的時間單位：1 格 = 1/60 秒。
const int framesPerSecond = 60;

/// 電腦能存的最大整數（約 9.2 × 10^18）。
const int _largestInt = 0x7FFFFFFFFFFFFFFF;

/// 秒數換成最近的格數；剛好在兩格中間時，取離 0 比較遠的那一格
/// （120.5 格 → 121 格，-120.5 格 → -121 格）。
int secondsToFrame(double seconds) {
  if (!seconds.isFinite) {
    throw ArgumentError.value(seconds, 'seconds', '秒數必須是有限的數字');
  }
  final frames = seconds * framesPerSecond;
  // 2^63 剛好超過能存的範圍；換算結果到這裡就存不下了
  if (frames.abs() >= 9223372036854775808.0) {
    throw ArgumentError.value(seconds, 'seconds', '秒數太大，換算後的格數存不下');
  }
  return frames.round();
}

/// 格數換成秒數。
double frameToSeconds(int frame) => frame / framesPerSecond;

/// 影片長度裡有幾個完整的格子（往下取，不超過影片）。
int videoLengthInFrames(Duration duration) {
  if (duration.isNegative) {
    throw ArgumentError.value(duration, 'duration', '影片長度不能是負的');
  }
  if (duration.inMicroseconds > _largestInt ~/ framesPerSecond) {
    throw ArgumentError.value(duration, 'duration', '影片太長，換算時的數字存不下');
  }
  return duration.inMicroseconds *
      framesPerSecond ~/
      Duration.microsecondsPerSecond;
}

/// 片段列上的秒數文字：一律四捨五入到小數 1 位（用整數算，不受小數誤差影響）。
/// 10 格 → 「0.2」、289 格 → 「4.8」、3597 格（59.95 秒）→ 「60.0」。
String clipSecondsLabel(int frames) {
  final tenths = (frames * 10 + framesPerSecond ~/ 2) ~/ framesPerSecond;
  return '${tenths ~/ 10}.${tenths % 10}';
}
