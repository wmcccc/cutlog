import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/clip_kind.dart';
import '../logic/frame_time.dart';
import '../logic/strip_layout.dart';
import '../media/cover_maker.dart';
import 'covers_controller.dart';
import 'export_controller.dart';
import 'import_controller.dart';
import 'sequence_controller.dart';
import 'timeline_controller.dart';

/// 窄於這個寬度的格子不放文字（放不下）。
const double _labelMinWidth = 48;

/// 剪輯頁下面的長條時間軸：每段寬度照剪後長度。
///
/// 整條畫面時播放線固定在中間，手指拖＝換位置，播放時自己跟著走。
/// 點一段就打開那段（打開的有框）。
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

  /// 手指按在上面：這時自己捲會把手指的拖動吃掉。
  int _fingers = 0;

  /// 使用者正在拖（含放手後的滑行）。
  bool _userScrolling = false;

  /// 打開（或匯入）的那段完全不在畫面上時，捲到看得到。
  void _reveal(StripLayout layout, int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final left = layout.startOf(index);
      final right = left + layout.widthOf(index);
      // 捲動量 = 中間那條線在時間軸上的位置
      final half = position.viewportDimension / 2;
      if (right > position.pixels - half && left < position.pixels + half) {
        return;
      }
      _scroll.animateTo(
        (left + right) / 2,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  /// 讓播放線指到 [offset]。
  void _follow(double offset) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (_fingers > 0 || _userScrolling) return;
      if ((_scroll.position.pixels - offset).abs() > 0.5) {
        _scroll.jumpTo(offset);
      }
    });
  }

  bool _onScroll(ScrollNotification note, StripLayout layout) {
    final controller = ref.read(sequenceControllerProvider.notifier);
    if (note is ScrollStartNotification && note.dragDetails != null) {
      _userScrolling = true;
      controller.startScrub();
    } else if (note is ScrollUpdateNotification && _userScrolling) {
      controller.scrubTo(layout.frameAt(note.metrics.pixels));
    } else if (note is ScrollEndNotification && _userScrolling) {
      _userScrolling = false;
      controller.endScrub();
    }
    return false;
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

    final layout = StripLayout(clips);
    // 整條畫面開著時，播放線跟著它
    final (whole, frame) = ref.watch(
      sequenceControllerProvider.select(
        (s) => (s.player != null, s.shownFrame),
      ),
    );

    // 打開（或匯入）了新的一段：在這一格畫面量好新長度之後捲過去
    if (opened is ImportLoaded && !identical(opened, _revealed)) {
      _revealed = opened;
      if (opened.index < clips.length) _reveal(layout, opened.index);
    }
    if (whole) {
      _follow(layout.offsetOf(frame));
    } else {
      _userScrolling = false;
    }

    return SizedBox(
      height: 88,
      child: Listener(
        onPointerDown: (_) => _fingers++,
        onPointerUp: (_) => _fingers--,
        onPointerCancel: (_) => _fingers--,
        child: LayoutBuilder(
          builder: (context, constraints) => Stack(
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: (note) => whole && _onScroll(note, layout),
                child: ListView.builder(
                  key: const ValueKey('clip-strip'),
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  // 兩端留半個畫面，頭尾才對得到中間
                  padding: EdgeInsets.symmetric(
                    horizontal: constraints.maxWidth / 2,
                  ),
                  itemExtentBuilder: (index, _) =>
                      index < clips.length ? layout.widthOf(index) : null,
                  itemCount: clips.length,
                  itemBuilder: (context, index) => _Cell(
                    index: index,
                    clip: clips[index],
                    width: layout.widthOf(index),
                    selected: index == selected,
                    failed: index == failed,
                    cover: covers.ready[CoverMaker.nameFor(clips[index])],
                    coverError:
                        covers.unreadable.contains(clips[index].file) ||
                        covers.errors.containsKey(
                          CoverMaker.nameFor(clips[index]),
                        ),
                    onTap: exporting
                        ? null
                        : () => ref
                              .read(importControllerProvider.notifier)
                              .open(index),
                  ),
                ),
              ),
              if (whole)
                const IgnorePointer(
                  child: Center(
                    child: SizedBox(
                      key: ValueKey('playhead'),
                      width: 2,
                      height: double.infinity,
                      child: ColoredBox(color: Colors.red),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({
    required this.index,
    required this.clip,
    required this.width,
    required this.selected,
    required this.failed,
    required this.cover,
    required this.coverError,
    required this.onTap,
  });

  final int index;
  final Clip clip;
  final double width;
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
    // 左右不留空隙：寬度要跟時間一一對應
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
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
                  fit: BoxFit.fitHeight,
                  alignment: Alignment.centerLeft,
                  repeat: ImageRepeat.repeatX,
                  errorBuilder: (context, error, stack) =>
                      const Icon(Icons.broken_image, size: 16),
                ),
              if (width >= _labelMinWidth)
                Align(
                  // 靠左：長片段的中間常常在畫面外
                  alignment: Alignment.bottomLeft,
                  child: Container(
                    color: Colors.black54,
                    padding: const EdgeInsets.all(2),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${clipSecondsLabel(clip.end - clip.start)} 秒',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white),
                        ),
                        Text(
                          kind,
                          maxLines: 1,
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
