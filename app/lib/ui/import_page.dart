import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'clip_strip.dart';
import 'covers_controller.dart';
import 'edit_bar.dart';
import 'export_controller.dart';
import 'export_view.dart';
import 'import_controller.dart';
import 'preview_view.dart';
import 'sequence_view.dart';
import 'timeline_controller.dart';

/// 剪輯頁：上面是整條預覽（或打開的那段和剪點），中間匯出，下面是長條時間軸和匯入鈕。
/// （檔名沿用第 1 步的 import_page.dart。）
class ImportPage extends ConsumerWidget {
  const ImportPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notes = ref.watch(startupNotesProvider);
    final coverErrors = ref.watch(
      coversControllerProvider.select((s) => s.errors.values.toList()),
    );
    final timeline = ref.watch(timelineControllerProvider);
    final exporting = ref.watch(exportControllerProvider.select((s) => s.busy));
    final importing = ref.watch(
      importControllerProvider.select(
        (s) => s is ImportLoading && s.index == null,
      ),
    );

    // 打開了某一段（含讀取中、打不開）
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

    // 從拍攝頁打開時才有地方回去（單獨測剪輯頁時沒有）
    final canGoBack = ModalRoute.of(context)?.canPop ?? false;

    return Scaffold(
      appBar: AppBar(
        title: const Text('cutlog'),
        automaticallyImplyLeading: false,
        leading: canGoBack
            ? IconButton(
                key: const ValueKey('back-to-camera'),
                tooltip: '回拍攝頁',
                icon: const Icon(Icons.arrow_back),
                // 匯出中不能回去（返回鍵也擋住，見 editor_route.dart）
                onPressed: exporting
                    ? null
                    : () => Navigator.of(context).maybePop(),
              )
            : null,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final note in notes) SelectableText(note),
                    for (final error in coverErrors)
                      SelectableText(
                        error,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    _TimelineStatus(timeline: timeline, locked: exporting),
                    const SequenceView(),
                    if (single)
                      TextButton.icon(
                        key: const ValueKey('back-to-timeline'),
                        onPressed: exporting
                            ? null
                            : () => ref
                                  .read(importControllerProvider.notifier)
                                  .reset(),
                        icon: const Icon(Icons.view_timeline),
                        label: const Text('回整條'),
                      ),
                    _OpenedView(timeline: timeline),
                    const SizedBox(height: 16),
                    PreviewView(maxHeightFraction: single ? 0.3 : 0.6),
                    const SizedBox(height: 16),
                    const ExportView(),
                  ],
                ),
              ),
            ),
            const EditBar(),
            const ClipStrip(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  // 匯入中、匯出中、整理中、存檔壞掉時停用
                  onPressed: importing || exporting || !timeline.ready
                      ? null
                      : () =>
                            ref.read(importControllerProvider.notifier).pick(),
                  child: const Text('從相簿匯入'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 時間軸本身的狀態：讀取中、整理中、存檔壞掉（含清空鈕）、沒有片段。
class _TimelineStatus extends ConsumerWidget {
  const _TimelineStatus({required this.timeline, required this.locked});

  final TimelineState timeline;
  final bool locked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final error = timeline.error;
    if (error != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectableText(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const Text('現在不能錄影、不能匯入。'),
          FilledButton.tonal(
            key: const ValueKey('clear-timeline'),
            onPressed: locked ? null : () => _confirmClear(context, ref),
            child: const Text('清空時間軸，重新開始'),
          ),
        ],
      );
    }
    if (!timeline.loaded) return const Text('讀取中…');
    if (timeline.organizing) return const Text('整理中…');
    if (timeline.clips.isEmpty) {
      return const Text('還沒有片段：按左上角 ← 回拍攝頁開始拍，或從相簿匯入');
    }
    return const SizedBox.shrink();
  }

  Future<void> _confirmClear(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空時間軸？'),
        content: const Text('時間軸上所有片段會被清掉（影片檔不會刪）。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey('confirm-clear'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await ref.read(timelineControllerProvider.notifier).clear();
    } catch (e, stack) {
      ref.read(startupNotesProvider.notifier).add('清空時間軸失敗：$e\n$stack');
    }
  }
}

/// 打開的那一段：讀取中、完整錯誤、解析度與長度；還沒點任何一段時的提示。
class _OpenedView extends ConsumerWidget {
  const _OpenedView({required this.timeline});

  final TimelineState timeline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(importControllerProvider);
    return switch (state) {
      ImportIdle() =>
        timeline.ready && timeline.clips.isNotEmpty
            ? const Text('點下面的一段來打開')
            : const SizedBox.shrink(),
      ImportLoading() => const Text('讀取中…'),
      ImportLoaded(:final path, :final info, :final index) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('第 ${index + 1} 段'),
          if (info != null) ...[
            Text('解析度：${info.displayWidth} × ${info.displayHeight}'),
            Text('長度：${info.videoSeconds.toStringAsFixed(3)} 秒'),
          ] else
            const Text('靜止畫面（沒有影片資訊）'),
          Text('檔案：$path'),
        ],
      ),
      ImportFailed(:final message) => SelectableText(
        message,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    };
  }
}
