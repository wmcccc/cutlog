import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/clip.dart';
import '../logic/clip_kind.dart';
import '../logic/frame_time.dart';
import '../logic/reorder_layout.dart';
import '../logic/resize.dart';
import '../logic/sequence.dart';
import '../logic/strip_layout.dart';
import '../logic/timeline.dart';
import '../media/cover_maker.dart';
import 'covers_controller.dart';
import 'edit_controller.dart';
import 'export_controller.dart';
import 'import_controller.dart';
import 'sequence_controller.dart';
import 'timeline_controller.dart';

/// 手指一按到把手就算開始拖，不用先移動一段、也不用等：
/// 不然按住不動超過 0.5 秒，外面「長按換順序」會搶走，變成在換順序。
class _HandleDragRecognizer extends HorizontalDragGestureRecognizer {
  _HandleDragRecognizer({super.debugOwner}) {
    dragStartBehavior = DragStartBehavior.down;
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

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

  // ---- 拖邊緣改長短 ----

  /// 正在拖邊緣的那一段（從 0 算起）；null = 沒在拖。放手後存好之前也還是它。
  int? _trimIndex;
  bool _trimStart = false;
  Clip? _trimFrom;
  Clip? _trimTo;
  int _trimVideoLength = 0;
  int _trimFrames0 = 0;
  double _trimO0 = 0;
  double _trimW0 = 0;
  double _trimFx = 0;
  double _trimFx0 = 0;

  /// 手指靠邊自動捲了多少。
  double _trimAuto = 0;

  /// 拖開頭時左邊多墊的空白：結尾留在原處、整條往右退，需要往左捲的空間。
  double _extraLeft = 0;
  Timer? _trimTimer;
  List<Clip> _trimOriginal = const [];

  double _localX(Offset global) =>
      (context.findRenderObject()! as RenderBox).globalToLocal(global).dx;

  void _trimBegin(
    int index,
    List<Clip> clips,
    StripLayout layout,
    bool fromStart,
    int videoLength,
    DragStartDetails d,
  ) {
    if (_trimIndex != null) return;
    unawaited(ref.read(sequenceControllerProvider.notifier).startScrub());
    _viewport = (context.findRenderObject()! as RenderBox).size.width;
    _trimOriginal = clips;
    _trimFrom = clips[index];
    _trimTo = clips[index];
    _trimStart = fromStart;
    _trimVideoLength = videoLength;
    _trimFrames0 = clipFrames(clips[index]);
    _trimO0 = _scroll.offset;
    _trimW0 = layout.widthOf(index);
    _trimAuto = 0;
    _trimFx = _trimFx0 = _localX(d.globalPosition);
    setState(() {
      _trimIndex = index;
      _extraLeft = fromStart ? _trimW0 : 0;
    });
    _trimTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      var step = 0.0;
      if (_trimFx < 48) step = -6;
      if (_trimFx > _viewport - 48) step = 6;
      if (step == 0 || !_scroll.hasClients) return;
      if (step < 0 && _scroll.offset <= 0.5) return;
      _trimAuto += step;
      _trimRecompute();
    });
  }

  void _trimMove(DragUpdateDetails d) {
    if (_trimIndex == null) return;
    _trimFx = _localX(d.globalPosition);
    _trimRecompute();
  }

  /// 手指現在的位置 → 這段該有幾格 → 新的剪點，預覽跟到那一格。
  void _trimRecompute() {
    final index = _trimIndex;
    final from = _trimFrom;
    if (index == null || from == null || !mounted) return;
    // 手指從按下去起移動多少（加上靠邊自動捲的），就是這邊移動多少
    final moved = _trimFx - _trimFx0;
    final delta = _trimStart ? -moved - _trimAuto : moved + _trimAuto;
    final frames = (_trimFrames0 + delta / pointsPerFrame).round();
    final to = resizeClip(
      from,
      fromStart: _trimStart,
      frames: frames,
      videoLength: _trimVideoLength,
    );
    if (!sameClips([to], [_trimTo!])) setState(() => _trimTo = to);
    // 時間軸上的位置還是看原本的範圍；縮圖則直接顯示新邊緣那一格原片
    final newEdge = _trimStart ? to.start : to.end - 1;
    final inOld = newEdge.clamp(from.start, from.end - 1);
    ref
        .read(sequenceControllerProvider.notifier)
        .scrubClipTo(
          Sequence(_trimOriginal).globalOf(index, inOld),
          index,
          newEdge,
        );
    ref
        .read(trimTotalProvider.notifier)
        .show(Sequence([..._trimOriginal]..[index] = to).totalFrames);
  }

  Future<void> _trimEnd() async {
    final index = _trimIndex;
    final from = _trimFrom;
    final to = _trimTo;
    _trimTimer?.cancel();
    _trimTimer = null;
    if (index == null || from == null || to == null) return;
    final sequence = ref.read(sequenceControllerProvider.notifier);
    if (sameClips([from], [to])) {
      sequence.cancelScrub();
    } else {
      await ref
          .read(editControllerProvider.notifier)
          .resize(index, from, to, fromStart: _trimStart);
    }
    if (!mounted) return;
    ref.read(trimTotalProvider.notifier).show(null);
    setState(() {
      _trimIndex = null;
      _extraLeft = 0;
    });
  }

  /// 拖的時候照目前的長短捲：拖結尾，開頭那邊不動；拖開頭，結尾留在螢幕原處。
  void _trimScroll(StripLayout layout) {
    final index = _trimIndex;
    if (index == null) return;
    final grown = layout.widthOf(index) - _trimW0;
    final wanted = _trimStart
        ? _trimO0 + _extraLeft + grown + _trimAuto
        : _trimO0 + _trimAuto;
    final target = wanted.clamp(0.0, layout.width + _extraLeft);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _trimIndex == null) return;
      if ((_scroll.position.pixels - target).abs() > 0.5) {
        _scroll.jumpTo(target);
      }
    });
  }

  Widget _handle({
    required double left,
    required bool fromStart,
    required int index,
    required List<Clip> clips,
    required StripLayout layout,
    required int videoLength,
  }) => Positioned(
    left: left,
    top: 0,
    bottom: 0,
    width: 40,
    child: RawGestureDetector(
      key: ValueKey(fromStart ? 'trim-left' : 'trim-right'),
      behavior: HitTestBehavior.opaque,
      gestures: {
        _HandleDragRecognizer:
            GestureRecognizerFactoryWithHandlers<_HandleDragRecognizer>(
              _HandleDragRecognizer.new,
              (r) {
                r.onStart = (d) {
                  _trimBegin(index, clips, layout, fromStart, videoLength, d);
                };
                r.onUpdate = _trimMove;
                r.onEnd = (_) => unawaited(_trimEnd());
                r.onCancel = () => unawaited(_trimEnd());
              },
            ),
      },
      child: Align(
        alignment: fromStart ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 14,
          height: 56,
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: Colors.deepPurple, width: 2),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    ),
  );

  /// 手指按在上面：這時自己捲會把手指的拖動吃掉。
  int _fingers = 0;

  /// 使用者正在拖（含放手後的滑行）。
  bool _userScrolling = false;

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
    var clips = ref.watch(timelineControllerProvider.select((s) => s.clips));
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

    // 拖邊緣時，那一段先照拖的長度畫
    final trimmed = _trimIndex;
    final trimTo = _trimTo;
    final stored = clips;
    if (trimmed != null && trimTo != null && trimmed < clips.length) {
      clips = [...clips]..[trimmed] = trimTo;
    }
    final layout = StripLayout(clips);
    // 整條畫面開著時，播放線跟著它
    final (whole, frame) = ref.watch(
      sequenceControllerProvider.select(
        (s) => (s.player != null, s.shownFrame),
      ),
    );
    _trimScroll(layout);

    // 選到的那段有把手：影片要讀得到原片長度，靜止段沒有上限
    var handleIndex = trimmed;
    var videoLength = _trimVideoLength;
    if (handleIndex == null && opened is ImportLoaded && !exporting) {
      final i = opened.index;
      final base = i < stored.length ? stored[i] : null;
      if (base != null && whole) {
        final length = opened.info?.lengthInFrames ?? 0;
        try {
          validateClip(base, videoLength: length);
          handleIndex = i;
          videoLength = length;
        } on ClipException {
          // 存檔不合理的段：不給把手（選取時上面已有完整錯誤）
        }
      }
    }

    if (whole && trimmed == null) {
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
                      padding: EdgeInsets.only(
                        left: constraints.maxWidth / 2 + _extraLeft,
                        right: constraints.maxWidth / 2,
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
                if (handleIndex != null && _from == null)
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: _scroll,
                      builder: (context, _) {
                        final offset = _scroll.hasClients ? _scroll.offset : 0;
                        final origin =
                            constraints.maxWidth / 2 + _extraLeft - offset;
                        final i = handleIndex!;
                        return Stack(
                          children: [
                            _handle(
                              left: origin + layout.startOf(i) - 34,
                              fromStart: true,
                              index: i,
                              clips: stored,
                              layout: layout,
                              videoLength: videoLength,
                            ),
                            _handle(
                              left:
                                  origin +
                                  layout.startOf(i) +
                                  layout.widthOf(i) -
                                  6,
                              fromStart: false,
                              index: i,
                              clips: stored,
                              layout: layout,
                              videoLength: videoLength,
                            ),
                          ],
                        );
                      },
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
