import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/sequence.dart';
import '../logic/timeline.dart';
import 'edit_controller.dart';
import 'export_controller.dart';
import 'import_controller.dart';
import 'timeline_controller.dart';
import 'sequence_controller.dart';
import 'text_edit_controller.dart';

/// 長條時間軸上面的一排：復原、重做、分割、刪除。
class EditBar extends ConsumerWidget {
  const EditBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final edit = ref.watch(editControllerProvider);
    final timeline = ref.watch(timelineControllerProvider);
    final opened = ref.watch(importControllerProvider);
    final exporting = ref.watch(exportControllerProvider.select((s) => s.busy));
    final controller = ref.read(editControllerProvider.notifier);

    // 樣式編輯中（文字的 ✓／✕ 還沒按）不能做別的剪輯
    final styling = ref.watch(textStyleOpenProvider);
    final free =
        !edit.busy &&
        !exporting &&
        !styling &&
        timeline.ready &&
        !(opened is ImportLoading && opened.index == null);
    final canDelete =
        free &&
        (opened is ImportLoaded ||
            (opened is ImportFailed && opened.index != null));

    // 紅線那一格在哪一段（拖動中位置還沒定，不算）
    final (line, dragging, hasPlayer) = ref.watch(
      sequenceControllerProvider.select(
        (s) => (s.shownFrame, s.scrub != null, s.player != null),
      ),
    );
    final spot = hasPlayer && !dragging && timeline.clips.isNotEmpty
        ? Sequence(timeline.clips).locate(line)
        : null;
    final lineClip = spot == null ? null : timeline.clips[spot.index];
    final canSplit =
        lineClip != null && canSplitAt(lineClip, spot!.sourceFrame);
    final tooClose = lineClip != null && !canSplit;

    // 速度、音量：要選一段才能改；打不開的段不能改（沒辦法預覽）
    final loaded = opened is ImportLoaded ? opened : null;
    final still = loaded != null && loaded.clip.isStill;
    final canTune = free && loaded != null && !still;
    // 定格：紅線那一段要是影片
    final lineStill = lineClip != null && lineClip.isStill;
    final canFreeze = free && lineClip != null && !lineStill;
    final noSound = loaded != null && !still && loaded.info?.hasAudio == false;
    final nothingSelected =
        opened is ImportIdle && timeline.ready && timeline.clips.isNotEmpty;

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
        // 文字、時間戳操作的錯誤（樣式面板開著時面板自己會顯示）
        if (!styling)
          if (ref.watch(textEditControllerProvider.select((s) => s.error))
              case final error?)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 80),
              child: SingleChildScrollView(
                child: SelectableText(
                  error,
                  key: const ValueKey('text-error'),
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
            button('split', '分割', free && canSplit ? controller.split : null),
            button('delete', '刪除', canDelete ? controller.delete : null),
          ],
        ),
        Row(
          children: [
            button(
              'speed',
              '速度',
              canTune ? () => _tune(context, loaded.clip, speed: true) : null,
            ),
            button(
              'volume',
              '音量',
              canTune && !noSound
                  ? () => _tune(context, loaded.clip, speed: false)
                  : null,
            ),
            button('freeze', '定格', canFreeze ? controller.freeze : null),
          ],
        ),
        if (noSound) const Text('這段沒有聲音'),
        if (still) Text('${_stillName(loaded.clip)}沒有速度和音量'),
        if (lineStill) Text('${_stillName(lineClip)}不能做定格'),
        if (nothingSelected) const Text('先點一段'),
        Row(
          children: [
            button(
              'add-black',
              '加黑畫面',
              free ? () => controller.addSolid(ClipType.black) : null,
            ),
            button(
              'add-white',
              '加白畫面',
              free ? () => controller.addSolid(ClipType.white) : null,
            ),
            // 沒有片段時不能加文字；從紅線那一格開始
            button(
              'text-add',
              '文字',
              free && timeline.clips.isNotEmpty
                  ? () =>
                        ref.read(textEditControllerProvider.notifier).add(line)
                  : null,
            ),
            // 開著就關、關著就開；按鈕上寫現在的狀態
            button(
              'timestamp-toggle',
              timeline.timestamp.enabled ? '時間戳：開' : '時間戳：關',
              free && timeline.clips.isNotEmpty
                  ? ref
                        .read(textEditControllerProvider.notifier)
                        .toggleTimestamp
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}

String _stillName(Clip clip) => switch (clip.type) {
  ClipType.black => '黑畫面',
  ClipType.white => '白畫面',
  ClipType.photo => '照片',
  ClipType.freeze => '定格',
  ClipType.video => '影片',
};

/// 速度或音量的滑桿面板。放開滑桿才存（一次一個復原步驟）。
void _tune(BuildContext context, Clip clip, {required bool speed}) {
  showModalBottomSheet<void>(
    context: context,
    builder: (_) => _TuneSheet(initial: clip, speed: speed),
  );
}

class _TuneSheet extends ConsumerStatefulWidget {
  const _TuneSheet({required this.initial, required this.speed});

  final Clip initial;
  final bool speed;

  @override
  ConsumerState<_TuneSheet> createState() => _TuneSheetState();
}

class _TuneSheetState extends ConsumerState<_TuneSheet> {
  late double _value = widget.speed
      ? widget.initial.speed / 10
      : widget.initial.volume.toDouble();

  @override
  Widget build(BuildContext context) {
    final speed = widget.speed;
    final label = speed
        ? '速度 ${(_value / 10).toStringAsFixed(1)} 倍'
        : '音量 ${_value.round()}%';
    final edit = ref.read(editControllerProvider.notifier);
    // SafeArea：不然滑桿會被手機底部的導覽列蓋住、點不到（2026-12-12 手機實測）
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label),
            Slider(
              key: ValueKey(speed ? 'speed-slider' : 'volume-slider'),
              // 速度每格 0.1 倍（50～200 → 5～20 個十分位）；音量每格 1%
              min: speed ? minSpeed / 10 : 0,
              max: speed ? maxSpeed / 10 : maxVolume.toDouble(),
              divisions: speed ? (maxSpeed - minSpeed) ~/ 10 : maxVolume,
              value: _value,
              onChanged: (v) => setState(() => _value = v),
              onChangeEnd: (v) => speed
                  ? edit.setSpeed((v * 10).round())
                  : edit.setVolume(v.round()),
            ),
          ],
        ),
      ),
    );
  }
}
