/// 找 app 的正式資料夾（實驗 R4 定案用官方 `path_provider`）。
library;

import 'package:path_provider/path_provider.dart';

/// 回傳 app 正式資料夾的絕對路徑；系統不會自動清掉裡面的東西。
typedef AppDirectory = Future<String> Function();

/// 手機上的正式資料夾（例：`/data/user/0/com.cutlog.app/files`）。
Future<String> appSupportDirectory() async =>
    (await getApplicationSupportDirectory()).path;
