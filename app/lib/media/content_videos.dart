import 'package:flutter/services.dart';

/// 相簿影片目前的大小和修改時間（秒）。
class ContentStat {
  const ContentStat({required this.size, required this.modified});

  final int size;
  final int modified;
}

/// 照片 EXIF 記的拍攝時間原文（`2026:12:12 18:56:20`）和時區（`+08:00`）；沒記是 null。
typedef ExifTime = ({String? dateTime, String? offset});

/// 用相簿位置（content URI）要做的事，原生那邊是 `ContentVideos.kt`。
/// 失敗丟 [PlatformException]（訊息是 Android 的完整錯誤）。
class ContentVideos {
  const ContentVideos();

  static const _channel = MethodChannel('cutlog/content_videos');

  /// 選片途中畫面被系統收掉過，選到的結果回來時沒有人在等，原生會通知這裡。
  /// 比開始聽還早送到的通知，Flutter 會先留著。傳 null 代表不聽了。
  void onPickLost(void Function()? listener) {
    _channel.setMethodCallHandler(
      listener == null
          ? null
          : (call) async {
              if (call.method != 'pickLost') {
                throw MissingPluginException('不認得原生的呼叫：${call.method}');
              }
              listener();
            },
    );
  }

  /// 開相簿選一支影片；按取消回傳 null。
  Future<String?> pick() => _channel.invokeMethod<String>('pick');

  /// 開檔案挑選畫面選一個字型檔，回傳位置；按取消回傳 null。
  /// 已經開著時丟 [PlatformException]（代碼 BUSY）。
  Future<String?> pickFont() => _channel.invokeMethod<String>('pickFont');

  /// 檔案的顯示名稱（含副檔名）；系統沒給回傳 null。
  Future<String?> displayName(String uri) =>
      _channel.invokeMethod<String>('displayName', {'uri': uri});

  /// 把整個檔案讀進來（字型用）；打不開或太大丟 [PlatformException]。
  Future<Uint8List> readBytes(String uri) async {
    final bytes = await _channel.invokeMethod<Uint8List>('readBytes', {
      'uri': uri,
    });
    if (bytes == null) throw StateError('讀檔案：原生沒有回傳內容\n$uri');
    return bytes;
  }

  /// 系統說這個位置是什麼類型（例：`image/jpeg`、`video/mp4`）；系統不知道就是 null。
  Future<String?> mimeType(String uri) =>
      _channel.invokeMethod<String>('mimeType', {'uri': uri});

  /// 保留讀取權限，app 重開後還能讀。
  Future<void> take(String uri) =>
      _channel.invokeMethod<void>('take', {'uri': uri});

  /// 放掉保留的權限；本來就沒有保留也算成功。
  Future<void> release(String uri) =>
      _channel.invokeMethod<void>('release', {'uri': uri});

  /// 目前保留著權限的全部位置。
  Future<List<String>> persisted() async {
    final list = await _channel.invokeListMethod<String>('persisted');
    if (list == null) throw StateError('讀保留中的權限：原生沒有回傳清單');
    return list;
  }

  /// 真的打開檔案讀大小和時間；打不開就丟錯，所以也用來查原因。
  Future<ContentStat> stat(String uri) async {
    final map = await _channel.invokeMapMethod<String, Object?>('stat', {
      'uri': uri,
    });
    final size = map?['size'];
    final modified = map?['modified'];
    if (size is! int || size < 0 || modified is! int) {
      throw StateError('讀相簿影片資訊：原生回傳不對（$map）\n$uri');
    }
    return ContentStat(size: size, modified: modified);
  }

  /// 讀照片 EXIF 的拍攝時間（位置可以是相簿位置或檔案路徑）。
  /// 原生回傳的格式不對丟 [StateError]，原生失敗丟 [PlatformException]。
  Future<ExifTime> exifTime(String uri) async {
    final raw = await _channel.invokeMethod<Object?>('exifTime', {'uri': uri});
    final map = raw is Map ? raw : null;
    final dateTime = map?['dateTime'];
    final offset = map?['offset'];
    if (map == null ||
        (dateTime != null && dateTime is! String) ||
        (offset != null && offset is! String)) {
      throw StateError('讀照片 EXIF 的拍攝時間：原生回傳不對（$raw）\n$uri');
    }
    return (dateTime: dateTime as String?, offset: offset as String?);
  }
}
