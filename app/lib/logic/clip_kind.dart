/// 片段列上的標記：相簿位置是匯入的；app 裡的檔案看檔名開頭。
library;

import 'video_source.dart';

enum ClipKind { recorded, imported, unknown }

ClipKind clipKindOf(String file) {
  if (isContentUri(file)) return ClipKind.imported;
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
