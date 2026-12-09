import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/clip_kind.dart';
import '../logic/frame_time.dart';
import '../media/cover_maker.dart';
import 'covers_controller.dart';
import 'export_controller.dart';
import 'import_controller.dart';
import 'timeline_controller.dart';

/// 每一格的寬度（含間隔），固定寬度才算得出要捲到哪裡。
const double clipCellExtent = 96;

/// 剪輯頁下面那條橫的片段列：每格＝剪後秒數＋錄影／匯入標記，可左右捲，打開的那段有框。
class ClipStrip extends ConsumerStatefulWidget {
  const ClipStrip({super.key});

  @override
  ConsumerState<ClipStrip> createState() => _ClipStripState();
}

class _ClipStripState extends ConsumerState<ClipStrip> {
  final _scroll = ScrollController();

  /// 已經捲過去看的那次打開。
  ImportLoaded? _revealed;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// 打開（或匯入）的那段不在畫面上時，捲到看得到。
  void _reveal(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final left = index * clipCellExtent;
      final right = left + clipCellExtent;
      final visibleLeft = position.pixels;
      final visibleRight = visibleLeft + position.viewportDimension;
      if (left >= visibleLeft && right <= visibleRight) return;
      final target = right - position.viewportDimension;
      // 剛加一段時，Flutter 的 maxScrollExtent 要等下一次捲動才會更新，
      // 所以用片段數自己算可以捲到哪裡；捲動途中它會自己更新
      final contentExtent =
          ref.read(timelineControllerProvider).clips.length * clipCellExtent;
      _scroll.animateTo(
        target.clamp(0.0, contentExtent - position.viewportDimension),
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final clips = ref.watch(timelineControllerProvider.select((s) => s.clips));
    final opened = ref.watch(importControllerProvider);
    final exporting = ref.watch(exportControllerProvider.select((s) => s.busy));
    final covers = ref.watch(coversControllerProvider);
    final selected = switch (opened) {
      ImportLoaded(:final index) => index,
      ImportLoading(:final index) => index,
      ImportFailed(:final index) => index,
      ImportIdle() => null,
    };
    final failed = opened is ImportFailed ? opened.index : null;

    // 打開（或匯入）了新的一段：在這一格畫面量好新長度之後捲過去
    if (opened is ImportLoaded && !identical(opened, _revealed)) {
      _revealed = opened;
      _reveal(opened.index);
    }

    return SizedBox(
      height: 88,
      child: ListView.builder(
        key: const ValueKey('clip-strip'),
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        itemExtent: clipCellExtent,
        itemCount: clips.length,
        itemBuilder: (context, index) => _Cell(
          index: index,
          clip: clips[index],
          selected: index == selected,
          failed: index == failed,
          cover: covers.ready[CoverMaker.nameFor(clips[index])],
          coverError: covers.errors.containsKey(
            CoverMaker.nameFor(clips[index]),
          ),
          onTap: exporting
              ? null
              : () => ref.read(importControllerProvider.notifier).open(index),
        ),
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({
    required this.index,
    required this.clip,
    required this.selected,
    required this.failed,
    required this.cover,
    required this.coverError,
    required this.onTap,
  });

  final int index;
  final Clip clip;
  final bool selected;
  final bool failed;

  /// 封面 jpg 路徑；還沒做好是 null。
  final String? cover;

  /// 封面做失敗了（完整錯誤顯示在頁面上）。
  final bool coverError;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final kind = clipKindLabel(clipKindOf(clip.file));
    return Padding(
      padding: const EdgeInsets.all(4),
      child: InkWell(
        key: ValueKey('clip-cell-$index'),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(
              color: failed
                  ? scheme.error
                  : selected
                  ? scheme.primary
                  : Colors.black26,
              width: selected || failed ? 3 : 1,
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (cover != null)
                Image.file(
                  File(cover!),
                  key: ValueKey('clip-cover-$index'),
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stack) =>
                      const Icon(Icons.broken_image, size: 16),
                ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  width: double.infinity,
                  color: Colors.black54,
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${clipSecondsLabel(clip.end - clip.start)} 秒',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white),
                      ),
                      Text(
                        kind,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (failed || coverError)
                Positioned(
                  top: 2,
                  right: 2,
                  child: Icon(
                    failed ? Icons.error : Icons.image_not_supported,
                    color: scheme.error,
                    size: 16,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
