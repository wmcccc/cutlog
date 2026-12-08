import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'ui/import_controller.dart';
import 'ui/import_page.dart';

void main() {
  runApp(const ProviderScope(child: MainApp()));
}

class MainApp extends StatelessWidget {
  const MainApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(home: _Startup());
  }
}

/// 開 app 時讀回上次的影片和剪點（只做一次）。
class _Startup extends ConsumerStatefulWidget {
  const _Startup();

  @override
  ConsumerState<_Startup> createState() => _StartupState();
}

class _StartupState extends ConsumerState<_Startup> {
  @override
  void initState() {
    super.initState();
    // 建畫面途中不能改狀態，等第一格畫完
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(importControllerProvider.notifier).restore();
    });
  }

  @override
  Widget build(BuildContext context) => const ImportPage();
}
