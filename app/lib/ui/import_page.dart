import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'export_controller.dart';
import 'export_view.dart';
import 'import_controller.dart';
import 'preview_view.dart';

/// 匯入畫面：選影片，顯示長度、解析度。
class ImportPage extends ConsumerWidget {
  const ImportPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(importControllerProvider);
    final loading = state is ImportLoading;
    final notes = ref.watch(startupNotesProvider);
    // 匯出中不能換影片：FFmpeg 正在讀原片
    final exporting = ref.watch(exportControllerProvider.select((s) => s.busy));

    return Scaffold(
      appBar: AppBar(title: const Text('cutlog')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(
                // 讀取中停用，避免連點開兩次相簿
                onPressed: loading || exporting
                    ? null
                    : () => ref.read(importControllerProvider.notifier).pick(),
                child: const Text('從相簿選影片'),
              ),
              for (final note in notes) SelectableText(note),
              const SizedBox(height: 16),
              _StateView(state),
              const SizedBox(height: 16),
              const PreviewView(),
              const SizedBox(height: 16),
              const ExportView(),
            ],
          ),
        ),
      ),
    );
  }
}

class _StateView extends StatelessWidget {
  const _StateView(this.state);

  final ImportState state;

  @override
  Widget build(BuildContext context) {
    return switch (state) {
      ImportIdle() => const SizedBox.shrink(),
      ImportLoading() => const Text('讀取中…'),
      ImportLoaded(:final path, :final info) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('解析度：${info.displayWidth} × ${info.displayHeight}'),
          Text('長度：${info.videoSeconds.toStringAsFixed(3)} 秒'),
          Text('檔案：$path'),
        ],
      ),
      // 完整錯誤，可以選取複製
      ImportFailed(:final message) => SelectableText(
        message,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    };
  }
}
