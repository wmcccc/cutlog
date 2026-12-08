/// 找 app 的正式資料夾（實驗 R4 的兩種方法，比較完只留一種）。
library;

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// 回傳 app 正式資料夾的絕對路徑；系統不會自動清掉裡面的東西。
typedef AppDirectory = Future<String> Function();

/// 依名稱選方法；打錯字直接丟錯。
AppDirectory appDirectoryFor(String method, {AppDirectory? pathProvider}) =>
    switch (method) {
      'path_provider' =>
        pathProvider ??
            () async => (await getApplicationSupportDirectory()).path,
      'channel' => _fromChannel,
      _ => throw ArgumentError.value(
        method,
        'APP_DIR',
        '只能是 path_provider 或 channel',
      ),
    };

/// 方法 2：叫 `MediaStoreSaver.kt` 回傳 `filesDir`。
Future<String> _fromChannel() async {
  const channel = MethodChannel('cutlog/media_store');
  final path = await channel.invokeMethod<String>('filesDir');
  if (path == null || !path.startsWith('/')) {
    throw StateError('原生程式回傳的資料夾不能用：「$path」');
  }
  return path;
}
