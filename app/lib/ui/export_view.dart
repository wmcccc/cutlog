import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'export_controller.dart';
import 'import_controller.dart';
import 'sequence_controller.dart';

/// 匯出區：匯出／取消按鈕、結果、完整錯誤、還沒存進相簿的影片。
class ExportView extends ConsumerWidget {
  const ExportView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(exportControllerProvider);
    final controller = ref.read(exportControllerProvider.notifier);
    final clips = ref.watch(exportableClipsProvider);
    // 打開某一段時沒有匯出鈕（結果和錯誤照樣顯示）
    final single = ref.watch(
      importControllerProvider.select(
        (s) => switch (s) {
          ImportIdle() => false,
          ImportLoaded() => true,
          ImportLoading(:final index) => index != null,
          ImportFailed(:final index) => index != null,
        },
      ),
    );
    // 拖動中不能匯出
    final scrubbing = ref.watch(
      sequenceControllerProvider.select((s) => s.scrub != null),
    );
    final canExport =
        state.checked && !state.busy && clips != null && !scrubbing;
    final error = TextStyle(color: Theme.of(context).colorScheme.error);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!state.checked) const Text('開 app 檢查中…'),
        if (!single)
          FilledButton(
            onPressed: canExport ? controller.export : null,
            child: const Text('匯出'),
          ),
        if (state.phase == ExportPhase.exporting) ...[
          const Text('匯出中…（請先不要離開 app）'),
          FilledButton.tonal(
            onPressed: state.cancelling ? null : controller.cancel,
            child: Text(state.cancelling ? '取消中…' : '取消匯出'),
          ),
        ],
        if (state.phase == ExportPhase.saving) const Text('存進相簿中…'),
        if (state.message case final message?) SelectableText(message),
        for (final problem in state.problems)
          SelectableText(problem, style: error),
        if (state.unsaved.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text('還沒存進相簿的影片：'),
          for (final path in state.unsaved) ...[
            Text(path.substring(path.lastIndexOf('/') + 1)),
            FilledButton.tonal(
              onPressed: state.checked && !state.busy
                  ? () => controller.saveUnsaved(path)
                  : null,
              child: Text(path == state.retry ? '再存一次' : '存進相簿'),
            ),
          ],
        ],
      ],
    );
  }
}
