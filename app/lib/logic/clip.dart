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

/// 剪點不合理時丟出 [ClipException]。
void validateClip(Clip clip, {required int videoLength}) =>
    throw UnimplementedError();
