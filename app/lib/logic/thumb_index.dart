/// 拖動預覽的縮圖：第幾秒該用第幾張。
///
/// 第一段每 [coarseStepSeconds] 秒 1 張；第二段每秒 [fineThumbsPerSecond] 張。
library;

/// 第一段：每幾秒抽 1 張。
const int coarseStepSeconds = 4;

/// 第二段：每秒幾張。
const int fineThumbsPerSecond = 5;

enum ThumbStage { coarse, fine }

/// 第一段要抽縮圖的時間點：0、4、8…秒，只取比影片長度小的（結尾那一刻沒有畫面）。
List<Duration> coarseThumbTimes(Duration videoLength) {
  _checkLength(videoLength);
  const step = Duration(seconds: coarseStepSeconds);
  return [for (var t = Duration.zero; t < videoLength; t += step) t];
}

/// 拖到 [position] 時要用第幾張（從 0 開始數）。
///
/// 取「不晚於 [position] 的最後一張」。[count] 是實際做出來的張數：
/// 算出來超過就用最後一張，不指到不存在的圖。
/// [position] 可以剛好等於 [videoLength]（播完時位置停在結尾）。
int thumbIndex({
  required Duration position,
  required Duration videoLength,
  required ThumbStage stage,
  required int count,
}) {
  _checkLength(videoLength);
  if (count <= 0) {
    throw ArgumentError.value(count, 'count', '縮圖張數必須大於 0');
  }
  if (position.isNegative || position > videoLength) {
    throw ArgumentError.value(
      _seconds(position),
      'position',
      '位置必須在 0 到影片長度 ${_seconds(videoLength)} 秒之間',
    );
  }

  final us = position.inMicroseconds;
  final index = switch (stage) {
    ThumbStage.coarse =>
      us ~/ (coarseStepSeconds * Duration.microsecondsPerSecond),
    ThumbStage.fine =>
      us * fineThumbsPerSecond ~/ Duration.microsecondsPerSecond,
  };
  return index < count ? index : count - 1;
}

void _checkLength(Duration videoLength) {
  if (videoLength <= Duration.zero) {
    throw ArgumentError.value(
      _seconds(videoLength),
      'videoLength',
      '影片長度必須大於 0 秒',
    );
  }
}

/// 例：14.378（錯誤訊息用，看得懂幾秒）。
String _seconds(Duration d) =>
    (d.inMicroseconds / Duration.microsecondsPerSecond).toString();
