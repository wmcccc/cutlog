/// 片段種類。沒寫的存檔都是影片。
enum ClipType { video, photo, black, white, freeze }

/// 時間軸上的一個片段：哪支影片，從第幾格到第幾格。
///
/// 靜止段（照片、黑、白、定格）沒有速度和音量；`start`～`end` 是它顯示的
/// 長度（黑白的 file 是空的；定格的 file 是來源影片，[freezeAt] 是停的那格）。
class Clip {
  const Clip({
    required this.file,
    required this.start,
    required this.end,
    this.speed = defaultSpeed,
    this.volume = defaultVolume,
    this.type = ClipType.video,
    this.freezeAt = 0,
  });

  factory Clip.black({required int frames}) =>
      Clip(file: '', start: 0, end: frames, type: ClipType.black);

  factory Clip.white({required int frames}) =>
      Clip(file: '', start: 0, end: frames, type: ClipType.white);

  factory Clip.photo(String file, {required int frames}) =>
      Clip(file: file, start: 0, end: frames, type: ClipType.photo);

  factory Clip.freeze(String file, {required int at, required int frames}) =>
      Clip(
        file: file,
        start: 0,
        end: frames,
        type: ClipType.freeze,
        freezeAt: at,
      );

  final String file;
  final int start;
  final int end;
  final ClipType type;

  /// 定格停在來源影片的第幾格（只有定格用）。
  final int freezeAt;

  bool get isStill => type != ClipType.video;
  bool get isSolid => type == ClipType.black || type == ClipType.white;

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
    type: type,
    freezeAt: freezeAt,
  );
}

const int defaultSpeed = 100;
const int minSpeed = 50;
const int maxSpeed = 200;
const int defaultVolume = 100;

/// 照片、黑白、定格預設長度：3 秒（之後做「設定」頁時可改）。
const int defaultStillFrames = 180;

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
  if (clip.isStill) {
    _validateStill(clip, videoLength);
    return;
  }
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

void _validateStill(Clip clip, int videoLength) {
  if (clip.isSolid) {
    if (clip.file.isNotEmpty) {
      throw ClipException('黑白素材不該有檔案：${clip.file}');
    }
  } else if (clip.file.trim().isEmpty) {
    throw const ClipException('照片或定格的檔案路徑是空的');
  }
  if (clip.start < 0) {
    throw ClipException('剪點開始是負數：${clip.start}');
  }
  if (clip.end <= clip.start) {
    throw ClipException('長度必須大於 0：開始 ${clip.start}，結尾 ${clip.end}');
  }
  if (clip.speed != defaultSpeed || clip.volume != defaultVolume) {
    throw const ClipException('照片、黑白、定格不能設速度或音量');
  }
  if (clip.type == ClipType.freeze) {
    if (videoLength <= 0) {
      throw ClipException('定格的來源影片長度不正確：$videoLength 格');
    }
    if (clip.freezeAt < 0 || clip.freezeAt >= videoLength) {
      throw ClipException(
        '定格停的那格超出原片：第 ${clip.freezeAt} 格，原片只有 $videoLength 格',
      );
    }
  }
}
