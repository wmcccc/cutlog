import 'dart:io';

import 'package:flutter/services.dart';
import 'package:gal/gal.dart';

import 'exporter.dart' show tempSuffix;

/// 唯一會把影片寫進手機相簿的地方；測試時用假的代替。
abstract class GalleryWriter {
  /// 回傳影片在相簿裡的位置；做法拿不到位置時回傳 null。
  Future<String?> putVideo(String path, {required String album});
}

/// 正式用的相簿：交給套件 gal。
class GalGalleryWriter implements GalleryWriter {
  @override
  Future<String?> putVideo(String path, {required String album}) async {
    await Gal.putVideo(path, album: album);
    return null; // gal 不會告訴我們存到哪
  }
}

/// 自己寫的做法：交給 Android 原生程式用 MediaStore 存。
class MediaStoreGalleryWriter implements GalleryWriter {
  static const _channel = MethodChannel('cutlog/media_store');

  @override
  Future<String?> putVideo(String path, {required String album}) async {
    final String? location;
    try {
      location = await _channel.invokeMethod<String>('saveVideo', {
        'path': path,
        'album': album,
      });
    } on PlatformException catch (e) {
      final details = e.details;
      // Android 端有附清除結果，而且是 null，才能確定相簿沒有殘留
      final cleaned =
          details is Map &&
          details.containsKey('cleanupFailure') &&
          details['cleanupFailure'] == null;
      throw _MediaStoreFailure(_describe(e), leftoverPossible: !cleaned);
    }
    if (location == null || location.trim().isEmpty) {
      throw StateError('Android 端說存好了，卻沒有回傳相簿位置');
    }
    return location;
  }

  /// 清掉上次寫到一半留下的半成品，回傳清掉幾個。只在 app 啟動時呼叫。
  /// 失敗丟 [GallerySaveException]。
  Future<int> removeLeftovers() async {
    try {
      final count = await _channel.invokeMethod<int>('removeLeftovers', {
        'album': GallerySaver.album,
      });
      if (count == null) {
        throw StateError('Android 端沒有回傳清掉幾個');
      }
      return count;
    } on PlatformException catch (e) {
      throw GallerySaveException('清除相簿半成品失敗\n\n${_describe(e)}');
    } catch (e, stackTrace) {
      throw GallerySaveException('清除相簿半成品失敗\n\n$e\n$stackTrace');
    }
  }

  /// 把 Android 端的錯誤整理成完整的文字。
  static String _describe(PlatformException e) {
    final reason = switch (e.code) {
      'NOT_ENOUGH_SPACE' => '手機空間不足',
      'PERMISSION_DENIED' => '沒有權限存取相簿',
      'UNSUPPORTED_VERSION' => 'Android 版本太舊，還不支援存進相簿',
      _ => '未預期的錯誤',
    };
    final details = e.details;
    final trace = details is Map ? details['trace'] : details;
    final cleanup = details is Map ? details['cleanupFailure'] : null;
    return [
      reason,
      '代碼：${e.code}',
      '原文：${e.message}',
      '系統的錯誤追蹤：\n$trace',
      if (cleanup != null) '清掉相簿裡的半成品也失敗：$cleanup',
    ].join('\n');
  }
}

class _MediaStoreFailure implements Exception {
  const _MediaStoreFailure(this.detail, {required this.leftoverPossible});

  final String detail;
  final bool leftoverPossible;

  @override
  String toString() => detail;
}

class GallerySaveResult {
  const GallerySaveResult({this.location, this.deleteFailure});

  /// 影片在相簿裡的位置；存檔做法拿不到時是 null。
  final String? location;

  /// 影片已經在相簿，但 app 那份刪不掉時才有：完整原因。
  final String? deleteFailure;
}

class GallerySaveException implements Exception {
  const GallerySaveException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 把匯出好的影片存進相簿，成功後刪掉 app 裡的那份。
class GallerySaver {
  GallerySaver(this.writer, {required this.exportDirectory}) {
    final parts = exportDirectory.split('/');
    final clean =
        parts.length > 1 &&
        parts.first.isEmpty &&
        parts.skip(1).every((p) => p.isNotEmpty && p != '.' && p != '..');
    if (!clean) {
      throw ArgumentError('匯出資料夾必須是乾淨的完整路徑：$exportDirectory');
    }
  }

  static const album = 'cutlog';

  final GalleryWriter writer;

  /// 匯出成品所在的資料夾。只有這裡第一層的檔案可以存、可以刪。
  final String exportDirectory;

  bool _busy = false;

  /// 失敗丟 [GallerySaveException]，app 那份保留。
  Future<GallerySaveResult> save(String path) async {
    if (_busy) {
      throw const GallerySaveException('正在存進相簿，請等它結束');
    }
    _busy = true;
    try {
      _check(path);
      final location = await _write(path);
      return GallerySaveResult(
        location: location,
        deleteFailure: await _delete(path),
      );
    } finally {
      _busy = false;
    }
  }

  /// 列出 [directory] 裡（不進子資料夾）還沒進相簿的成品，只列不刪。
  /// 資料夾不存在回空清單；讀不了就讓 [FileSystemException] 往外丟。
  static Future<List<String>> listUnsaved(Directory directory) async {
    if (!directory.existsSync()) return [];
    final paths = <String>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.path.substring(entity.path.lastIndexOf('/') + 1);
      if (_nameProblem(name) == null) paths.add(entity.path);
    }
    return paths..sort();
  }

  // ---------------------------------------------------------------------------

  /// 檔名不是匯出成品時回傳原因，是的話回傳 null。
  static String? _nameProblem(String name) {
    if (!name.endsWith('.mp4')) return '只能存小寫副檔名 .mp4 的影片';
    if (name == '.mp4') return '檔名是空的';
    // 系統把點開頭的檔案當隱藏檔：存得進去，但相簿不認它是影片
    if (name.startsWith('.')) return '點開頭的檔名在相簿裡看不到';
    if (name.endsWith(tempSuffix)) return '這是還沒驗證完的暫存檔';
    return null;
  }

  /// 存相簿成功後會刪檔，所以這裡擋掉任何不是匯出成品的東西（特別是原片）。
  void _check(String path) {
    Never reject(String reason) =>
        throw GallerySaveException('沒有存進相簿，$reason：$path');

    if (path.trim().isEmpty) reject('路徑是空的');

    final prefix = '$exportDirectory/';
    final name = path.startsWith(prefix) ? path.substring(prefix.length) : null;
    if (name == null || name.contains('/')) {
      reject('只能存匯出資料夾（$exportDirectory）裡的檔案');
    }
    final problem = _nameProblem(name);
    if (problem != null) reject(problem);

    switch (FileSystemEntity.typeSync(path, followLinks: false)) {
      case FileSystemEntityType.notFound:
        reject('檔案不存在');
      case FileSystemEntityType.link:
        reject('這是連結，不是匯出的檔案');
      case FileSystemEntityType.file:
        break;
      default:
        reject('這不是檔案');
    }
    if (File(path).lengthSync() == 0) reject('檔案是 0 位元組');
  }

  Future<String?> _write(String path) async {
    try {
      return await writer.putVideo(path, album: album);
    } on _MediaStoreFailure catch (e) {
      throw _failure(path, e.detail, leftoverPossible: e.leftoverPossible);
    } on GalException catch (e) {
      throw _failure(
        path,
        '${_describeType(e.type)}\n$e\n'
        '系統的錯誤追蹤：\n${e.platformException.details}',
      );
    } catch (e, stackTrace) {
      throw _failure(path, '$e\n$stackTrace');
    }
  }

  static GallerySaveException _failure(
    String path,
    String detail, {
    bool leftoverPossible = true,
  }) => GallerySaveException(
    '存進相簿失敗。影片還留在 app 裡：$path\n'
    '${leftoverPossible ? '相簿裡可能留下不完整的檔案。' : '相簿裡沒有留下檔案。'}'
    '\n\n$detail',
  );

  static String _describeType(GalExceptionType type) => switch (type) {
    GalExceptionType.permissionDenied => '沒有權限存取相簿',
    GalExceptionType.notEnoughSpace => '手機空間不足',
    GalExceptionType.notSupportedFormat => '影片格式不支援',
    GalExceptionType.unexpected => '未預期的錯誤',
  };

  /// 刪不掉回傳完整原因，成功回傳 null。
  Future<String?> _delete(String path) async {
    try {
      await File(path).delete();
      return null;
    } on FileSystemException catch (e) {
      return '影片已存進相簿，但刪不掉 app 裡的那份 $path：'
          '${e.message}${e.osError == null ? '' : '（${e.osError}）'}';
    }
  }
}
