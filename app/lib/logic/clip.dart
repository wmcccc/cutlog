/// 時間軸上的一個片段：哪支影片，從第幾格到第幾格。
class Clip {
  const Clip({required this.file, required this.start, required this.end});

  final String file;
  final int start;
  final int end;
}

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
}
