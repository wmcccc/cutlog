import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'export_controller.dart';
import 'import_controller.dart';
import 'import_page.dart';
import 'sequence_controller.dart';

/// 拍攝頁固定直向，像手機內建相機（`docs/decisions.md` 產品第 36 題）。
const cameraPageOrientations = [DeviceOrientation.portraitUp];

/// 剪輯頁跟著手機轉。空的 = 交回系統，照手機的「自動旋轉」設定。
const editorOrientations = <DeviceOrientation>[];

/// 從拍攝頁打開剪輯頁（蓋在拍攝頁上面）。
///
/// 拍攝頁留在底下沒被丟掉，相機也一直開著，回來不用重開。
/// 回去用剪輯頁左上角的 ←，或手機的返回鍵／返回手勢。
void openEditor(BuildContext context) {
  unawaited(SystemChrome.setPreferredOrientations(editorOrientations));
  Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const EditorRoute()));
}

/// 剪輯頁外面包一層「什麼時候可以回拍攝頁」：
/// - 匯出中（含存相簿）不能回去：匯出不能跟相機搶資源，也不能中途換影片。
/// - 回去時預覽停播，不然聲音會被錄進去；畫面轉回固定直向。
class EditorRoute extends ConsumerWidget {
  const EditorRoute({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exporting = ref.watch(exportControllerProvider.select((s) => s.busy));
    return PopScope(
      canPop: !exporting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) return;
        ref.read(sequenceControllerProvider.notifier).pause();
        // 離開就取消選取：回來時那段可能已換位置
        ref.read(importControllerProvider.notifier).reset();
        unawaited(
          SystemChrome.setPreferredOrientations(cameraPageOrientations),
        );
      },
      child: const ImportPage(),
    );
  }
}
