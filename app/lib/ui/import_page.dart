import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'clip_strip.dart';
import 'covers_controller.dart';
import 'edit_bar.dart';
import 'export_controller.dart';
import 'export_view.dart';
import 'import_controller.dart';
import 'preview_space.dart';
import 'sequence_view.dart';
import 'stamp_track.dart';
import 'text_actions.dart';
import 'text_edit_controller.dart';
import 'text_style_panel.dart';
import 'text_track.dart';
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

    final stylePanel = ref.watch(textStyleOpenProvider);
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;

    // 從拍攝頁打開時才有地方回去（單獨測剪輯頁時沒有）
    final canGoBack = ModalRoute.of(context)?.canPop ?? false;

    // 樣式編輯中按返回鍵 = ✕（全部還原），留在剪輯頁
    return PopScope(
      canPop: !stylePanel,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && stylePanel) {
          ref.read(textEditControllerProvider.notifier).cancelPanel();
        }
      },
      child: Scaffold(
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
        // 點空白處（沒被按鈕、片段接走的點擊）取消選取，播放照舊
        body: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () {
            ref.read(importControllerProvider.notifier).reset();
            // 文字的選取也要一起取消（不然點頁面邊緣、按鈕之間回不去整頁）；
            // 樣式編輯中先照 ✓ 存起來
            unawaited(ref.read(textEditControllerProvider.notifier).tapBlank());
          },
          child: SafeArea(
            // 預覽最高多高，由整頁可用高度的固定比例決定（preview_space.dart）：
            // 只跟鍵盤、轉向有關，選取文字、軌道出現這類變化不會讓預覽跳動
            child: LayoutBuilder(
              builder: (context, page) => PreviewSpace(
                // 樣式面板開著時，面板就在預覽正下方、鍵盤只蓋住它的下半，
                // 預覽已經縮小，不能再放大（手機實測會被輸入框蓋住一半）
                maxHeight: keyboardUp && !stylePanel
                    ? page.maxHeight - editSheetReserve - 32
                    : page.maxHeight *
                          (stylePanel ? previewSharePanel : previewShare),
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
                            _TimelineStatus(
                              timeline: timeline,
                              locked: exporting,
                            ),
                            const SequenceView(),
                            _OpenedView(timeline: timeline),
                            const SizedBox(height: 16),
                            const ExportView(),
                          ],
                        ),
                      ),
                    ),
                    // 鍵盤升起（打字中）：收起用不到的按鈕和軌道，捲動區才分得到空間，
                    // 邊打字邊看得到預覽。TextEditHost 要一直在（它負責開打字視窗）
                    if (!keyboardUp) ...[const EditBar(), const TextActions()],
                    const TextEditHost(),
                    // 樣式面板開著時蓋住時間軸（預覽還看得到）
                    if (stylePanel)
                      const TextStylePanel()
                    else if (!keyboardUp) ...const [
                      ClipStrip(),
                      StampTrack(),
                      TextTrack(),
                    ],
                    if (!keyboardUp)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            // 匯入中、匯出中、整理中、存檔壞掉、樣式編輯中時停用
                            onPressed:
                                importing ||
                                    exporting ||
                                    stylePanel ||
                                    !timeline.ready
                                ? null
                                : () => ref
                                      .read(importControllerProvider.notifier)
                                      .pick(),
                            child: const Text('從相簿匯入'),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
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

/// 選的那一段：讀取中、打不開的完整錯誤；還沒選時的提示。
class _OpenedView extends ConsumerWidget {
  const _OpenedView({required this.timeline});

  final TimelineState timeline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(importControllerProvider);
    return switch (state) {
      ImportIdle() =>
        timeline.ready && timeline.clips.isNotEmpty
            ? const Text('點一段可以選取')
            : const SizedBox.shrink(),
      ImportLoading() => const Text('讀取中…'),
      ImportLoaded() => const SizedBox.shrink(),
      ImportFailed(:final message) => SelectableText(
        message,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    };
  }
}
