/// 時間軸上的一個片段：哪支影片，從第幾格到第幾格。
class Clip {
  const Clip({
    required this.file,
    required this.start,
    required this.end,
    this.speed = defaultSpeed,
    this.volume = defaultVolume,
  });

  final String file;
  final int start;
  final int end;

  /// 播放速度，整數百分比（100 = 1 倍，50～200）。
  final int speed;

  /// 音量，整數百分比（100 = 原音量，0～200）。
  final int volume;

  Clip copyWith({int? start, int? end, int? speed, int? volume}) => Clip(
    file: file,
    start: start ?? this.start,
    end: end ?? this.end,
    speed: speed ?? this.speed,
    volume: volume ?? this.volume,
  );
}

const int defaultSpeed = 100;
const int minSpeed = 50;
const int maxSpeed = 200;
const int defaultVolume = 100;

/// 音量上限；要放寬只改這個數字（預覽的放大見 `docs/decisions.md`）。
const int maxVolume = 200;

/// 這一段在時間軸上占幾格：剪點長度 ÷ 速度，四捨五入，最少 1 格。
/// 預覽、片段列、匯出都用這個，長度才會一致。
int clipFrames(Clip clip) {
  final n = (clip.end - clip.start) * 100 + clip.speed ~/ 2;
  final frames = n ~/ clip.speed;
  return frames < 1 ? 1 : frames;
}

/// 這一段的時間軸第 [offset] 格，是剪點開頭往後第幾格原片。
int sourceOffset(Clip clip, int offset) => (offset * clip.speed + 50) ~/ 100;

/// 剪點開頭往後第 [source] 格原片，是這一段的時間軸第幾格。
int timelineOffset(Clip clip, int source) =>
    (source * 100 + clip.speed ~/ 2) ~/ clip.speed;

/// 剪點不合理。
class ClipException implements Exception {
  const ClipException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 剪點不合理時丟出 [ClipException]；好幾個錯誤同時發生時，只報下面順序的第一個。
void validateClip(Clip clip, {required int videoLength}) {
  if (clip.file.trim().isEmpty) {
    throw const ClipException('影片檔案路徑是空的');
  }
  if (videoLength <= 0) {
    throw ClipException('影片長度不正確：$videoLength 格');
  }
  if (clip.start < 0) {
    throw ClipException('剪點開始是負數：${clip.start}');
  }
  if (clip.end <= clip.start) {
    throw ClipException('剪點結尾必須大於開始：開始 ${clip.start}，結尾 ${clip.end}');
  }
  if (clip.end > videoLength) {
    throw ClipException('剪點超過影片長度：結尾 ${clip.end}，影片只有 $videoLength 格');
  }
  if (clip.speed < minSpeed || clip.speed > maxSpeed) {
    throw ClipException('速度要在 $minSpeed～$maxSpeed 之間：${clip.speed}');
  }
  if (clip.volume < 0 || clip.volume > maxVolume) {
    throw ClipException('音量要在 0～$maxVolume 之間：${clip.volume}');
  }
}
