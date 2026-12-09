/// 錄影中 app 被強制關掉時，相機套件留在快取區、沒收好的檔案。
library;

import 'dart:io';

import 'exporter.dart' show CleanupReport;

/// 開 app、**相機打開之前**呼叫：刪掉 [cacheDirectory] 正下方（不進子資料夾）
/// 檔名是 `REC…mp4` 的一般檔案。
///
/// 相機套件（`camera_android_camerax` 0.7.6+4）錄影時用
/// `File.createTempFile("REC", ".mp4", cacheDir)` 建檔，錄好後才由我們搬進 `videos/`；
/// 所以開 app 時還留在這裡的，都是上次沒收好的半成品。
/// 相機打開後就不能呼叫：可能刪到正在錄的檔案。
///
/// 刪不掉的不丟例外，記在 [CleanupReport.failures]。
Future<CleanupReport> deleteCameraLeftovers(Directory cacheDirectory) async {
  final deleted = <String>[];
  final failures = <String>[];
  if (!cacheDirectory.existsSync()) {
    return CleanupReport(deleted: deleted, failures: failures);
  }
  try {
    await for (final entity in cacheDirectory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.path.substring(entity.path.lastIndexOf('/') + 1);
      if (!name.startsWith('REC') || !name.endsWith('.mp4')) continue;
      try {
        await entity.delete();
        deleted.add(entity.path);
      } on FileSystemException catch (e) {
        failures.add('刪不掉相機留下的半成品 ${entity.path}：$e');
      }
    }
  } on FileSystemException catch (e) {
    failures.add('讀不了快取資料夾 ${cacheDirectory.path}：$e');
  }
  return CleanupReport(deleted: deleted, failures: failures);
}
