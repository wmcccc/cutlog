import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../media/exporter.dart' show CleanupReport;
import '../media/recording_leftovers.dart';
import 'camera_page.dart';

/// 開 app 時清掉相機留下的半成品，回傳清了哪些、哪些清不掉。
/// 相機套件把錄影暫存檔放在 app 的快取資料夾（`getTemporaryDirectory`，
/// Android 上就是 `cacheDir`）。
final cameraLeftoverCleanerProvider =
    Provider<Future<CleanupReport> Function()>(
      (ref) =>
          () async => deleteCameraLeftovers(await getTemporaryDirectory()),
    );

/// 開 app 先看到拍攝頁；按拍攝頁的縮圖按鈕才打開剪輯頁（見 editor_route.dart）。
/// 不用左右滑：滑片段列時很容易誤滑回拍攝頁（使用者決定，2026-12-09）。
class HomeShell extends StatelessWidget {
  /// [cameraReady] 是 false 時拍攝頁只顯示「準備相機中」：
  /// 相機打開之前要先清完上次留下的半成品，不然可能刪到正在錄的檔案。
  const HomeShell({super.key, required this.cameraReady});

  final bool cameraReady;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: cameraReady
        ? const CameraPage()
        : const Center(
            child: Text('準備相機中…', style: TextStyle(color: Colors.white)),
          ),
  );
}
