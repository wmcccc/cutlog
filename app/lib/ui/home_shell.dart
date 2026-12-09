import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../logic/recording_state.dart';
import '../media/exporter.dart' show CleanupReport;
import '../media/recording_leftovers.dart';
import 'camera_page.dart';
import 'export_controller.dart';
import 'import_page.dart';
import 'preview_controller.dart';
import 'recording_controller.dart';

/// 開 app 時清掉相機留下的半成品，回傳清了哪些、哪些清不掉。
/// 相機套件把錄影暫存檔放在 app 的快取資料夾（`getTemporaryDirectory`，
/// Android 上就是 `cacheDir`）。
final cameraLeftoverCleanerProvider =
    Provider<Future<CleanupReport> Function()>(
      (ref) =>
          () async => deleteCameraLeftovers(await getTemporaryDirectory()),
    );

/// 剪輯頁在左（第 0 頁）、拍攝頁在右（第 1 頁），開 app 先看到拍攝頁。
const int editorPageIndex = 0;
const int cameraPageIndex = 1;

/// 左右滑切換剪輯頁和拍攝頁。
///
/// - 錄影中（含開始中、停止中、收檔中、切換鏡頭中）鎖住：不然手指在錄影鈕上斜著滑會切頁。
/// - 匯出中（含存相簿）鎖住：匯出不能跟相機搶資源，也不能中途換影片。
/// - 滑到拍攝頁時，剪輯頁的預覽停播，不然聲音會被錄進去。
class HomeShell extends ConsumerStatefulWidget {
  /// [cameraReady] 是 false 時拍攝頁只顯示「準備相機中」：
  /// 相機打開之前要先清完上次留下的半成品，不然可能刪到正在錄的檔案。
  const HomeShell({super.key, required this.cameraReady});

  final bool cameraReady;

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  final _pages = PageController(initialPage: cameraPageIndex);

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final recordingBusy = ref.watch(
      recordingControllerProvider.select(
        (s) =>
            s.phase != RecordingPhase.ready &&
            s.phase != RecordingPhase.notReady,
      ),
    );
    final exporting = ref.watch(exportControllerProvider.select((s) => s.busy));
    final locked = recordingBusy || exporting;

    return PageView(
      controller: _pages,
      physics: locked
          ? const NeverScrollableScrollPhysics()
          : const PageScrollPhysics(),
      onPageChanged: (page) {
        if (page == cameraPageIndex) {
          ref.read(previewControllerProvider.notifier).pause();
        }
      },
      children: [
        const ImportPage(),
        Scaffold(
          backgroundColor: Colors.black,
          body: widget.cameraReady
              ? const CameraPage()
              : const Center(
                  child: Text('準備相機中…', style: TextStyle(color: Colors.white)),
                ),
        ),
      ],
    );
  }
}
