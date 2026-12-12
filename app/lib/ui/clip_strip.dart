import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/clip_kind.dart';
import '../logic/frame_time.dart';
import '../logic/reorder_layout.dart';
import '../logic/strip_layout.dart';
import '../media/cover_maker.dart';
import 'covers_controller.dart';
import 'edit_controller.dart';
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
    _autoScroll?.cancel();
    _scroll.dispose();
    _tiles.dispose();
    super.dispose();
  }

  // ---- 長按換順序 ----

  /// 正在拖的那一段（從 0 算起）；null = 沒在換順序。
  int? _from;

  /// 長按那一刻畫面上的那一段，移的時候拿來核對。
  Clip? _held;

  /// 手指在這條時間軸上的水平位置。
  double _fingerX = 0;
  double _viewport = 0;

  /// 放手了，正在存新順序；這時還顯示新順序的方塊。
  bool _settling = false;

  ScrollController _tiles = ScrollController();
  double _tilesStart = 0;
  Timer? _autoScroll;

  double get _tilesOffset => _tiles.hasClients ? _tiles.offset : _tilesStart;

  /// 被拖的方塊現在對著第幾個位置。
  int _dropIndex(int count) =>
      reorderIndexAt(_tilesOffset + _fingerX - _viewport, count);

  void _beginReorder(
    LongPressStartDetails details,
    StripLayout layout,
    List<Clip> clips,
    double viewport,
  ) {
    final busy =
        ref.read(exportControllerProvider).busy ||
        ref.read(editControllerProvider).busy ||
        !ref.read(timelineControllerProvider).ready;
    if (busy || clips.isEmpty || _from != null || !_scroll.hasClients) return;
    final x = _scroll.offset + details.localPosition.dx - viewport / 2;
    int? hit;
    for (var i = 0; i < clips.length; i++) {
      if (x >= layout.startOf(i) && x < layout.startOf(i) + layout.widthOf(i)) {
        hit = i;
      }
    }
    if (hit == null) return;
    // 整條在播就先停：換順序時預覽用不到，也不要一直播著
    unawaited(ref.read(sequenceControllerProvider.notifier).pause());
    _tiles.dispose();
    // 讓被按的那個方塊先在手指底下（方塊列左右各留一個畫面寬，不會被捲動範圍擋住）
    _tilesStart =
        hit * reorderTileWidth +
        reorderTileWidth / 2 -
        (details.localPosition.dx - viewport);
    _tiles = ScrollController(initialScrollOffset: _tilesStart);
    setState(() {
      _from = hit;
      _held = clips[hit!];
      _fingerX = details.localPosition.dx;
      _viewport = viewport;
      _settling = false;
    });
    _autoScroll?.cancel();
    _autoScroll = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _autoScrollTick(),
    );
  }

  void _autoScrollTick() {
    if (!mounted || _from == null || _settling || !_tiles.hasClients) return;
    final delta = autoScrollDelta(
      _fingerX,
      _viewport,
      pixels: _tiles.offset,
      maxScroll: _tiles.position.maxScrollExtent,
    );
    if (delta == 0) return;
    _tiles.jumpTo(_tiles.offset + delta);
    setState(() {});
  }

  void _moveFinger(LongPressMoveUpdateDetails details) {
    if (_from == null || _settling) return;
    setState(() => _fingerX = details.localPosition.dx);
  }

  Future<void> _endReorder(int count) async {
    final from = _from;
    final held = _held;
    if (from == null || held == null || _settling) return;
    final to = _dropIndex(count);
    if (to == from) return _leaveReorder();
    setState(() => _settling = true);
    try {
      await ref.read(editControllerProvider.notifier).move(from, to, held);
    } finally {
      if (mounted) _leaveReorder();
    }
  }

  /// 手勢被打斷（來電、切到背景）：不換。
  void _cancelReorder() {
    if (_from != null && !_settling) _leaveReorder();
  }

  void _leaveReorder() {
    _autoScroll?.cancel();
    _autoScroll = null;
    setState(() {
      _from = null;
      _held = null;
      _settling = false;
    });
  }

  /// 換順序時畫在最上面的方塊列。
  Widget _reorderLayer(List<Clip> clips, CoversState covers) {
    final from = _from!;
    final to = _dropIndex(clips.length);
    final order = [for (var i = 0; i < clips.length; i++) i]
      ..removeAt(from)
      ..insert(to, from);
    final scheme = Theme.of(context).colorScheme;
    Widget tile(int position, {required bool floating}) {
      final clip = clips[order[position]];
      final cover = covers.ready[CoverMaker.nameFor(clip)];
      return Container(
        key: floating ? const ValueKey('reorder-drag') : null,
        width: reorderTileWidth,
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 1),
        decoration: BoxDecoration(
          color: Colors.black12,
          border: Border.all(
            color: floating ? scheme.primary : Colors.black26,
            width: floating ? 3 : 1,
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (clip.isSolid)
              ColoredBox(
                color: clip.type == ClipType.black
                    ? Colors.black
                    : Colors.white,
              )
            else if (cover != null)
              Image.file(
                File(cover),
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) =>
                    const Icon(Icons.broken_image, size: 16),
              ),
            Align(
              alignment: Alignment.bottomLeft,
              child: Container(
                color: Colors.black54,
                padding: const EdgeInsets.all(2),
                child: Text(
                  '${order[position] + 1}',
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Positioned.fill(
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: Stack(
          children: [
            ListView.builder(
              controller: _tiles,
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.symmetric(horizontal: _viewport),
              itemExtent: reorderTileWidth,
              itemCount: clips.length,
              itemBuilder: (context, position) => Opacity(
                opacity: position == to ? 0.35 : 1,
                child: SizedBox(
                  key: ValueKey('reorder-tile-$position'),
                  width: reorderTileWidth,
                  child: tile(position, floating: false),
                ),
              ),
            ),
            if (!_settling)
              Positioned(
                left: _fingerX - reorderTileWidth / 2,
                top: 0,
                bottom: 0,
                child: IgnorePointer(child: tile(to, floating: true)),
              ),
          ],
        ),
      ),
    );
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
        onPointerCancel: (_) {
          _fingers--;
          _cancelReorder();
        },
        child: LayoutBuilder(
          builder: (context, constraints) => GestureDetector(
            onLongPressStart: (d) =>
                _beginReorder(d, layout, clips, constraints.maxWidth),
            onLongPressMoveUpdate: _moveFinger,
            onLongPressEnd: (_) => unawaited(_endReorder(clips.length)),
            // 撐滿：換順序時長條被 Offstage 藏起來（大小 0），沒有播放線的單段畫面
            // 裡 Stack 會縮成 0 寬，蓋在上面的方塊列就看不見
            child: Stack(
              fit: StackFit.expand,
              children: [
                Offstage(
                  offstage: _from != null,
                  child: NotificationListener<ScrollNotification>(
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
                if (_from != null) _reorderLayer(clips, covers),
              ],
            ),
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
    final kind = clipLabelOf(clip);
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
              if (clip.isSolid)
                ColoredBox(
                  key: ValueKey('clip-solid-$index'),
                  color: clip.type == ClipType.black
                      ? Colors.black
                      : Colors.white,
                )
              else if (cover != null)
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
                          '${clipSecondsLabel(clipFrames(clip))} 秒',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (clip.speed != defaultSpeed)
                              Text(
                                '${(clip.speed / 100).toStringAsFixed(1)}x',
                                maxLines: 1,
                                style: const TextStyle(
                                  color: Colors.amber,
                                  fontSize: 12,
                                ),
                              ),
                            if (clip.volume == 0)
                              Icon(
                                Icons.volume_off,
                                key: ValueKey('clip-muted-$index'),
                                color: Colors.white70,
                                size: 14,
                              ),
                          ],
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
