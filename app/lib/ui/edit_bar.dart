import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/frame_time.dart';
import '../logic/timeline.dart';
import 'edit_controller.dart';
import 'export_controller.dart';
import 'import_controller.dart';
import 'preview_controller.dart';
import 'timeline_controller.dart';
import 'trim_controller.dart';

/// 長條時間軸上面的一排：復原、重做、分割、刪除。
class EditBar extends ConsumerWidget {
  const EditBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final edit = ref.watch(editControllerProvider);
    final timeline = ref.watch(timelineControllerProvider);
    final opened = ref.watch(importControllerProvider);
    final trim = ref.watch(trimControllerProvider);
    final preview = ref.watch(previewControllerProvider);
    final exporting = ref.watch(exportControllerProvider.select((s) => s.busy));
    final controller = ref.read(editControllerProvider.notifier);

    final free =
        !edit.busy &&
        !exporting &&
        timeline.ready &&
        !(opened is ImportLoading && opened.index == null);
    final canDelete =
        free &&
        (opened is ImportLoaded ||
            (opened is ImportFailed && opened.index != null));

    // 分割切在目前預覽的位置；拖動中位置還沒定
    Duration? position;
    var tooClose = false;
    if (opened is ImportLoaded &&
        trim is TrimReady &&
        preview is PreviewReady &&
        preview.path == trim.path &&
        preview.scrub == null) {
      final at = preview.status.position;
      final frame = secondsToFrame(
        at.inMicroseconds / Duration.microsecondsPerSecond,
      );
      if (canSplitAt(trim.clip, frame)) {
        position = at;
      } else {
        tooClose = true;
      }
    }

    Widget button(String key, String label, VoidCallback? onPressed) =>
        Expanded(
          child: TextButton(
            key: ValueKey(key),
            onPressed: onPressed,
            child: Text(label),
          ),
        );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (edit.error case final error?)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 80),
            child: SingleChildScrollView(
              child: SelectableText(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ),
        if (tooClose) const Text('離剪點頭尾不到 0.1 秒，不能分割'),
        Row(
          children: [
            button(
              'undo',
              '復原',
              free && timeline.canUndo ? controller.undo : null,
            ),
            button(
              'redo',
              '重做',
              free && timeline.canRedo ? controller.redo : null,
            ),
            button(
              'split',
              '分割',
              free && position != null
                  ? () => controller.split(position!)
                  : null,
            ),
            button('delete', '刪除', canDelete ? controller.delete : null),
          ],
        ),
      ],
    );
  }
}
