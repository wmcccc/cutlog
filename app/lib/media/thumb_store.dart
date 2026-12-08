/// 縮圖放哪裡、何時清（實驗 R2 的兩種方法，比較完只留一種）。
library;

import 'dart:convert';
import 'dart:io';

import '../logic/thumb_index.dart';
import '../logic/video_source.dart';
import 'content_videos.dart';
import 'thumbnailer.dart';

/// 一支影片的縮圖位置。
class ThumbPlace {
  const ThumbPlace({
    required this.directory,
    this.coarse,
    this.fine,
    this.warnings = const [],
    this.identity,
  });

  /// 交給 [Thumbnailer] 的資料夾。
  final String directory;

  /// 之前做好、可以直接用的；沒有就是 null（兩個一起有或一起沒有）。
  final ThumbSet? coarse;
  final ThumbSet? fine;

  /// 不影響使用，但要讓使用者看到的問題。
  final List<String> warnings;

  /// 開始做縮圖當下的影片身分（方法 2 用）。
  final Map<String, Object>? identity;
}

class ThumbStoreException implements Exception {
  const ThumbStoreException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract class ThumbStore {
  /// 要做 [videoPath] 的縮圖了。
  Future<ThumbPlace> open(String videoPath);

  /// 兩段都做好了。
  Future<void> markComplete(
    ThumbPlace place, {
    required ThumbSet coarse,
    required ThumbSet fine,
  });

  /// 不再用這一份（換影片了）。清不掉時回傳完整錯誤。
  Future<String?> discard(ThumbPlace place);
}

/// 依名稱選方法；打錯字直接丟錯。
ThumbStore thumbStoreFor(
  String method, {
  required Future<String> Function() temp,
  required Future<String> Function() support,
  Future<ContentStat> Function(String uri)? contentStat,
}) => switch (method) {
  'temp' => TempThumbStore(temp),
  'cached' => CachedThumbStore(support, contentStat: contentStat),
  _ => throw ArgumentError.value(method, 'THUMB_STORE', '只能是 temp 或 cached'),
};

/// 方法 1：放 app 暫存區，換影片就刪；開 app 後第一次使用時清掉上次的。
class TempThumbStore implements ThumbStore {
  TempThumbStore(this.baseDirectory);

  final Future<String> Function() baseDirectory;

  bool _cleaned = false;
  int _count = 0;

  @override
  Future<ThumbPlace> open(String videoPath) async {
    final root = await _root(baseDirectory);
    final warnings = <String>[];
    if (!_cleaned) {
      _cleaned = true;
      final problem = await _delete(Directory(root));
      if (problem != null) warnings.add(problem);
    }
    final name = '${DateTime.now().microsecondsSinceEpoch}_${_count++}';
    return ThumbPlace(directory: '$root/$name', warnings: warnings);
  }

  @override
  Future<void> markComplete(
    ThumbPlace place, {
    required ThumbSet coarse,
    required ThumbSet fine,
  }) async {}

  @override
  Future<String?> discard(ThumbPlace place) =>
      _delete(Directory(place.directory));
}

/// 方法 2：放 app 正式資料夾，每支影片一個子資料夾，做完寫 `done.json`。
///
/// 目前只支援 1 段影片，所以開新的一支時把其他的刪掉。
class CachedThumbStore implements ThumbStore {
  CachedThumbStore(this.baseDirectory, {this.contentStat});

  final Future<String> Function() baseDirectory;

  /// 相簿位置（content URI）的大小和時間要問原生。
  final Future<ContentStat> Function(String uri)? contentStat;

  static const _marker = 'done.json';

  @override
  Future<ThumbPlace> open(String videoPath) async {
    final root = await _root(baseDirectory);
    // 先確認影片讀得到，讀不到就不要動舊的縮圖
    final identity = await _identityOf(videoPath);
    final directory = '$root/${_hash(jsonEncode(identity))}';
    final warnings = <String>[];

    try {
      await Directory(root).create(recursive: true);
      await for (final other in Directory(root).list(followLinks: false)) {
        if (other.path == directory) continue;
        final problem = await _delete(other);
        if (problem != null) warnings.add(problem);
      }
    } on FileSystemException catch (e) {
      throw ThumbStoreException('整理縮圖資料夾失敗：$root\n$e');
    }

    final marker = File('$directory/$_marker');
    try {
      if (await marker.exists()) {
        final json = jsonDecode(await marker.readAsString());
        final (coarse, fine) = await _readMarker(json, identity, directory);
        return ThumbPlace(
          directory: directory,
          coarse: coarse,
          fine: fine,
          warnings: warnings,
          identity: identity,
        );
      }
    } on FormatException catch (e) {
      warnings.add('縮圖紀錄壞了，重做縮圖：${marker.path}\n$e');
    } on FileSystemException catch (e) {
      warnings.add('讀不了縮圖紀錄，重做縮圖：${marker.path}\n$e');
    }

    // 沒有完整的一份：清掉做一半的
    final problem = await _delete(Directory(directory));
    if (problem != null) warnings.add(problem);
    return ThumbPlace(
      directory: directory,
      warnings: warnings,
      identity: identity,
    );
  }

  @override
  Future<void> markComplete(
    ThumbPlace place, {
    required ThumbSet coarse,
    required ThumbSet fine,
  }) async {
    List<String> relative(ThumbSet set) => [
      for (final f in set.files) f.substring(place.directory.length + 1),
    ];

    final marker = '${place.directory}/$_marker';
    try {
      // 先寫暫存檔再改名，不會留下寫一半的紀錄
      final temp = File('$marker.tmp');
      await temp.writeAsString(
        jsonEncode({
          ...place.identity!,
          'coarse': relative(coarse),
          'fine': relative(fine),
        }),
        flush: true,
      );
      await temp.rename(marker);
    } on FileSystemException catch (e) {
      throw ThumbStoreException('寫不了縮圖紀錄（下次會重做縮圖）：$marker\n$e');
    }
  }

  @override
  Future<String?> discard(ThumbPlace place) async => null;

  Future<Map<String, Object>> _identityOf(String videoPath) async {
    if (isContentUri(videoPath)) {
      final read = contentStat;
      if (read == null) throw ThumbStoreException('沒辦法讀相簿影片：$videoPath');
      try {
        final stat = await read(videoPath);
        return {
          'path': videoPath,
          'size': stat.size,
          'modified': stat.modified,
        };
      } catch (e, stack) {
        throw ThumbStoreException('讀不到相簿裡的影片：$videoPath\n$e\n$stack');
      }
    }
    final stat = await FileStat.stat(videoPath);
    if (stat.type != FileSystemEntityType.file) {
      throw ThumbStoreException('讀不到影片檔：$videoPath（${stat.type}）');
    }
    return {
      'path': videoPath,
      'size': stat.size,
      'modified': stat.modified.microsecondsSinceEpoch,
    };
  }

  /// 紀錄有任何不對就丟 [FormatException]。
  Future<(ThumbSet, ThumbSet)> _readMarker(
    Object? json,
    Map<String, Object> identity,
    String directory,
  ) async {
    if (json is! Map) throw FormatException('紀錄不是物件：$json');
    for (final entry in identity.entries) {
      if (json[entry.key] != entry.value) {
        throw FormatException(
          '${entry.key} 不符：紀錄是 ${json[entry.key]}，影片是 ${entry.value}',
        );
      }
    }

    Future<ThumbSet> set(ThumbStage stage) async {
      final names = json[stage.name];
      if (names is! List || names.isEmpty) {
        throw FormatException('${stage.name} 不是非空清單：$names');
      }
      final files = <String>[];
      for (final name in names) {
        if (name is! String ||
            name.isEmpty ||
            name.startsWith('/') ||
            name.split('/').contains('..')) {
          throw FormatException('${stage.name} 裡有不能用的檔名：$name');
        }
        final stat = await FileStat.stat('$directory/$name');
        if (stat.type != FileSystemEntityType.file || stat.size == 0) {
          throw FormatException('縮圖不見了或是空檔：$directory/$name');
        }
        files.add('$directory/$name');
      }
      return ThumbSet(stage: stage, files: files);
    }

    return (await set(ThumbStage.coarse), await set(ThumbStage.fine));
  }

  /// FNV-1a 64 位元：只用來取資料夾名字，內容是否相同另外比對紀錄。
  static String _hash(String text) {
    var h = 0xcbf29ce484222325;
    for (final byte in utf8.encode(text)) {
      h = (h ^ byte) * 0x100000001b3;
    }
    return h.toUnsigned(63).toRadixString(16);
  }
}

Future<String> _root(Future<String> Function() base) async {
  try {
    return '${await base()}/thumbs';
  } catch (e, stack) {
    throw ThumbStoreException('找不到放縮圖的資料夾\n$e\n$stack');
  }
}

/// 刪檔案或整個資料夾；本來就沒有不算錯。刪不掉回傳完整錯誤。
Future<String?> _delete(FileSystemEntity entity) async {
  try {
    await entity.delete(recursive: true);
    return null;
  } on PathNotFoundException {
    return null;
  } on FileSystemException catch (e) {
    return '刪不掉舊縮圖 ${entity.path}：$e';
  }
}
