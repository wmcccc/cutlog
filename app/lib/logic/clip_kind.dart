/// 片段列上的標記：看檔名開頭分得出是錄的還是匯入的。
library;

enum ClipKind { recorded, imported, unknown }

ClipKind clipKindOf(String file) {
  final name = file.substring(file.lastIndexOf('/') + 1);
  if (name.startsWith('rec_')) return ClipKind.recorded;
  if (name.startsWith('video_')) return ClipKind.imported;
  return ClipKind.unknown;
}

String clipKindLabel(ClipKind kind) => switch (kind) {
  ClipKind.recorded => '錄影',
  ClipKind.imported => '匯入',
  ClipKind.unknown => '?',
};
