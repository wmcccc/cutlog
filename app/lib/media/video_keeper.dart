/// 選進來的影片放哪裡（實驗 R3 定案用方法 1）。
library;

import 'dart:io';

import '../logic/recover_recordings.dart' show recordingPrefix;
import 'app_directory.dart';

class VideoKeepException implements Exception {
  const VideoKeepException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract class VideoKeeper {
  /// 把剛選到的影片收好，回傳之後要用、要存的位置。
  /// 失敗丟 [VideoKeepException]。
  Future<String> keep(String picked);

  /// 把剛錄好的影片收好（檔名 `rec_` 開頭，開 app 時才認得出來、能找回）。
  /// 失敗丟 [VideoKeepException]。
  Future<String> keepRecording(String recorded);

  /// 剪點已經不用 [source] 了。處理不掉時回傳完整錯誤。
  Future<String?> release(String source);

  /// app 裡沒被 [inUse] 用到的影片（只列出，不刪）。
  Future<List<String>> leftovers(String? inUse);

  /// 收好了、卻沒被 [inUse]（時間軸上所有片段的檔案）用到的錄影（只列出，不刪）。
  /// 失敗丟 [VideoKeepException]。
  Future<List<String>> orphanRecordings(Set<String> inUse);
}

/// 匯入的影片在 `videos/` 裡的檔名開頭。
const importPrefix = 'video_';

/// 把暫存複本搬（rename）進正式資料夾的 `videos/`。
class MoveVideoKeeper implements VideoKeeper {
  MoveVideoKeeper(this.baseDirectory, {this.now = DateTime.now});

  final AppDirectory baseDirectory;
  final DateTime Function() now;

  Future<String> _folder() async => '${await baseDirectory()}/videos';

  @override
  Future<String> keep(String picked) => _move(picked, importPrefix);

  @override
  Future<String> keepRecording(String recorded) =>
      _move(recorded, recordingPrefix);

  /// 搬成 `<prefix><微秒>.<原副檔名>`；同名就加 `_2`、`_3`…
  Future<String> _move(String picked, String prefix) async {
    try {
      final folder = await _folder();
      await Directory(folder).create(recursive: true);

      final name = picked.substring(picked.lastIndexOf('/') + 1);
      final dot = name.lastIndexOf('.');
      final extension = dot > 0 ? name.substring(dot) : '';
      final stem = '$folder/$prefix${now().microsecondsSinceEpoch}';
      // rename 會蓋掉同名檔，所以先找一個沒人用的名字
      var target = '$stem$extension';
      for (var i = 2; await _taken(target); i++) {
        target = '${stem}_$i$extension';
      }
      await File(picked).rename(target);
      return target;
    } catch (e, stack) {
      throw VideoKeepException('把影片搬進 app 資料夾失敗\n來源：$picked\n$e\n$stack');
    }
  }

  static Future<bool> _taken(String path) async =>
      await FileSystemEntity.type(path, followLinks: false) !=
      FileSystemEntityType.notFound;

  @override
  Future<String?> release(String source) async {
    try {
      final folder = await _folder();
      final name = source.startsWith('$folder/')
          ? source.substring(folder.length + 1)
          : '';
      // 資料庫的路徑可能被手動改過：只刪 videos/ 正下方的檔案
      if (name.isEmpty || name.contains('/') || name == '.' || name == '..') {
        return '不是 app 收進來的影片，不刪：「$source」';
      }
      await File(source).delete();
      return null;
    } on PathNotFoundException {
      return null;
    } catch (e, stack) {
      return '刪不掉舊影片：$source\n$e\n$stack';
    }
  }

  @override
  Future<List<String>> leftovers(String? inUse) async {
    final folder = Directory(await _folder());
    if (!await folder.exists()) return const [];
    final found = [
      await for (final entry in folder.list(followLinks: false))
        if (entry.path != inUse) entry.path,
    ];
    return found..sort();
  }

  @override
  Future<List<String>> orphanRecordings(Set<String> inUse) async {
    try {
      final folder = Directory(await _folder());
      if (!await folder.exists()) return const [];

      // 資料庫的路徑可能被手動改過、寫法不同（例：經過捷徑）：兩邊都換成真正的位置再比
      final used = {...inUse, for (final p in inUse) ?await _realPath(p)};
      final found = <String>[];
      await for (final entry in folder.list(followLinks: false)) {
        final name = entry.path.substring(entry.path.lastIndexOf('/') + 1);
        if (!name.startsWith(recordingPrefix)) continue;
        if (used.contains(entry.path)) continue;
        if (used.contains(await _realPath(entry.path))) continue;
        found.add(entry.path);
      }
      return found..sort();
    } catch (e, stack) {
      throw VideoKeepException('列出沒存進時間軸的錄影失敗\n$e\n$stack');
    }
  }

  /// 檔案真正的位置；不存在或讀不到回傳 null。
  static Future<String?> _realPath(String path) async {
    try {
      return await File(path).resolveSymbolicLinks();
    } on FileSystemException {
      return null;
    }
  }
}
