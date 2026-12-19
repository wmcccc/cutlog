import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'ui/editor_route.dart';
import 'ui/export_controller.dart';
import 'media/font_license.dart';
import 'ui/font_controller.dart';
import 'ui/import_controller.dart';
import 'ui/home_shell.dart';
import 'ui/pick_lost_watcher.dart';
import 'ui/timeline_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
  // 一開 app 是拍攝頁：固定直向（進剪輯頁才跟著手機轉，見 editor_route.dart）
  await SystemChrome.setPreferredOrientations(cameraPageOrientations);
  runApp(const ProviderScope(child: MainApp()));
}

class MainApp extends StatelessWidget {
  const MainApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(home: _Startup());
  }
}

/// 開 app 時讀回上次的影片和剪點、做匯出相關的檢查（只做一次）。
class _Startup extends ConsumerStatefulWidget {
  const _Startup();

  @override
  ConsumerState<_Startup> createState() => _StartupState();
}

class _StartupState extends ConsumerState<_Startup> {
  /// 相機留下的半成品清完了（失敗也算做完，原因會顯示在剪輯頁上方）。
  bool _cameraCleaned = false;

  @override
  void initState() {
    super.initState();
    // 建畫面途中不能改狀態，等第一格畫完
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(timelineControllerProvider.notifier).startup();
      // 匯入的字型要在畫文字之前讀好（畫面會在載好後重畫）
      ref.read(fontControllerProvider.notifier).ensureLoaded();
      ref.read(exportControllerProvider.notifier).startupCheck();
      _cleanCameraLeftovers();
    });
  }

  /// 要在相機打開之前做完，不然可能刪到正在錄的檔案。
  Future<void> _cleanCameraLeftovers() async {
    final notes = ref.read(startupNotesProvider.notifier);
    final clean = ref.read(cameraLeftoverCleanerProvider);
    try {
      final report = await clean();
      if (report.failures.isNotEmpty && mounted) {
        notes.add('清不掉相機留下的半成品\n${report.failures.join('\n')}');
      }
    } catch (e, stack) {
      if (mounted) notes.add('清相機留下的半成品失敗\n$e\n$stack');
    }
    if (mounted) setState(() => _cameraCleaned = true);
  }

  @override
  Widget build(BuildContext context) =>
      PickLostWatcher(child: HomeShell(cameraReady: _cameraCleaned));
}
