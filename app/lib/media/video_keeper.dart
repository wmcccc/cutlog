/// 選進來的影片放哪裡（實驗 R3，比較完只留一種）。
library;

import 'dart:io';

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

  /// 剪點已經不用 [source] 了。處理不掉時回傳完整錯誤。
  Future<String?> release(String source);

  /// app 裡沒被 [inUse] 用到的影片（只列出，不刪）。
  Future<List<String>> leftovers(String? inUse);
}

/// 依名稱選方法；打錯字直接丟錯。
VideoKeeper videoKeeperFor(String method, AppDirectory directory) =>
    switch (method) {
      'move' => MoveVideoKeeper(directory),
      'cache' => const CacheVideoKeeper(),
      _ => throw ArgumentError.value(method, 'VIDEO_KEEP', '只能是 move 或 cache'),
    };

/// 方法 1：把暫存複本搬（rename）進正式資料夾的 `videos/`。
class MoveVideoKeeper implements VideoKeeper {
  MoveVideoKeeper(this.baseDirectory, {this.now = DateTime.now});

  final AppDirectory baseDirectory;
  final DateTime Function() now;

  Future<String> _folder() async => '${await baseDirectory()}/videos';

  @override
  Future<String> keep(String picked) async {
    try {
      final folder = await _folder();
      await Directory(folder).create(recursive: true);

      final name = picked.substring(picked.lastIndexOf('/') + 1);
      final dot = name.lastIndexOf('.');
      final extension = dot > 0 ? name.substring(dot) : '';
      final stem = '$folder/video_${now().microsecondsSinceEpoch}';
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
}

/// 方法 2：不搬，直接用暫存區裡的那份。
class CacheVideoKeeper implements VideoKeeper {
  const CacheVideoKeeper();

  @override
  Future<String> keep(String picked) async => picked;

  @override
  Future<String?> release(String source) async => null;

  @override
  Future<List<String>> leftovers(String? inUse) async => const [];
}
