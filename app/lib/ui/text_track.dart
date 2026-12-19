/// 時間軸上的文字軌：片段那一排下面，一條軌一排，條上寫這句開頭幾個字。
///
/// 位置跟片段那一排用同一套換算（[StripLayout]），紅線在正中間，條跟著紅線走。
/// 拖整條搬動、拖兩邊改長短；拖的時候只改畫面，放開才存一步。
library;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/strip_layout.dart';
import '../logic/text_item.dart';
import '../logic/timeline_data.dart';
import 'font_controller.dart';
import 'font_problem_mark.dart';
import 'sequence_controller.dart';
import 'text_edit_controller.dart';
import 'timeline_controller.dart';

const double _rowHeight = 28;

/// 超過這麼多條軌就上下捲。
const int _visibleRows = 3;

/// 兩邊把手的寬度（條太短時縮小，中間留給搬動）。
const double _edge = 16;

enum _Drag { move, left, right }

class TextTrack extends ConsumerStatefulWidget {
  const TextTrack({super.key});

  @override
  ConsumerState<TextTrack> createState() => _TextTrackState();
}

class _TextTrackState extends ConsumerState<TextTrack> {
  int? _index;
  _Drag? _kind;
  double _dx = 0;

  @override
  Widget build(BuildContext context) {
    final (clips, texts) = ref.watch(
      timelineControllerProvider.select((s) => (s.clips, s.texts)),
    );
    if (texts.isEmpty) return const SizedBox.shrink();
    final (whole, frame) = ref.watch(
      sequenceControllerProvider.select(
        (s) => (s.player != null, s.shownFrame),
      ),
    );
    final selected = ref.watch(
      textEditControllerProvider.select((s) => s.selected),
    );
    // 字型載好、讀不到時文字軌要跟著重畫
    ref.watch(fontControllerProvider);
    final data = TimelineData(clips: clips, texts: texts);
    final layout = StripLayout(clips);
    final tracks = texts.fold<int>(
      0,
      (m, t) => t.track + 1 > m ? t.track + 1 : m,
    );
    final rows = tracks < _visibleRows ? tracks : _visibleRows;
    // 片段那一排在播放線指到的位置；條就畫在跟它對齊的地方
    final shown = layout.offsetOf(whole ? frame : 0);

    return SizedBox(
      key: const ValueKey('text-track'),
      height: rows * _rowHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final origin = constraints.maxWidth / 2 - shown;
          return SingleChildScrollView(
            key: const ValueKey('text-track-scroll'),
            child: SizedBox(
              height: tracks * _rowHeight,
              width: constraints.maxWidth,
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  for (var i = 0; i < texts.length; i++)
                    _bar(
                      i,
                      texts[i],
                      data,
                      layout,
                      origin,
                      frame,
                      selected == i,
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _bar(
    int i,
    TextItem item,
    TimelineData data,
    StripLayout layout,
    double origin,
    int line,
    bool selected,
  ) {
    final span = data.spanOf(item);
    var left = origin + layout.offsetOf(span.start);
    var right = origin + layout.offsetOf(span.end);
    if (_index == i) {
      switch (_kind) {
        case _Drag.move:
          left += _dx;
          right += _dx;
        case _Drag.left:
          left += _dx;
        case _Drag.right:
          right += _dx;
        case null:
      }
    }
    final width = right - left < 1 ? 1.0 : right - left;
    final edge = width / 3 < _edge ? width / 3 : _edge;
    final controller = ref.read(textEditControllerProvider.notifier);
    final fontProblem = ref
        .read(fontControllerProvider.notifier)
        .markFor(item.look.font);

    Widget zone(String key, _Drag kind, {double? l, double? r}) => Positioned(
      left: l,
      right: r,
      top: 0,
      bottom: 0,
      width: edge,
      child: GestureDetector(
        key: ValueKey(key),
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: (_) => _begin(i, kind),
        onHorizontalDragUpdate: (d) => setState(() => _dx += d.delta.dx),
        onHorizontalDragEnd: (_) => _end(i, span, layout),
        onHorizontalDragCancel: _cancel,
        child: Align(
          alignment: kind == _Drag.left
              ? Alignment.centerLeft
              : Alignment.centerRight,
          child: const SizedBox(
            width: 4,
            height: 14,
            child: ColoredBox(color: Colors.black54),
          ),
        ),
      ),
    );

    return Positioned(
      left: left,
      top: item.track * _rowHeight,
      width: width,
      height: _rowHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Stack(
          key: ValueKey('text-bar-$i'),
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onTap: () => controller.selectFromTrack(i, line),
              onHorizontalDragStart: (_) => _begin(i, _Drag.move),
              onHorizontalDragUpdate: (d) => setState(() => _dx += d.delta.dx),
              onHorizontalDragEnd: (_) => _end(i, span, layout),
              onHorizontalDragCancel: _cancel,
              child: DecoratedBox(
                key: selected ? ValueKey('text-bar-selected-$i') : null,
                decoration: BoxDecoration(
                  color: Colors.amber.shade200,
                  border: Border.all(
                    color: selected
                        ? Theme.of(context).colorScheme.primary
                        : Colors.black26,
                    width: selected ? 3 : 1,
                  ),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: edge),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      item.text.replaceAll('\n', ' '),
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      softWrap: false,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ),
            ),
            // 字型不能用：紅色 !（點了看原因）
            if (fontProblem != null)
              Positioned(
                right: edge + 2, // 放右側，不蓋到左邊的字
                top: 0,
                bottom: 0,
                child: Center(
                  child: FontProblemMark(
                    key: ValueKey('text-bar-font-problem-$i'),
                    what: '第 ${i + 1} 句文字',
                    problem: fontProblem,
                    size: 16,
                  ),
                ),
              ),
            zone('text-bar-left-$i', _Drag.left, l: 0),
            zone('text-bar-right-$i', _Drag.right, r: 0),
          ],
        ),
      ),
    );
  }

  void _begin(int i, _Drag kind) {
    _index = i;
    _kind = kind;
    _dx = 0;
  }

  void _cancel() => setState(() {
    _index = null;
    _kind = null;
    _dx = 0;
  });

  /// 放開：把拖的距離換成格數，存一步。
  void _end(int i, FrameSpan span, StripLayout layout) {
    final kind = _kind;
    final dx = _dx;
    _cancel();
    if (kind == null || dx == 0) return;
    final controller = ref.read(textEditControllerProvider.notifier);
    switch (kind) {
      case _Drag.move:
        controller.moveText(
          i,
          layout.frameAt(layout.offsetOf(span.start) + dx),
        );
      case _Drag.left:
        controller.resizeText(
          i,
          fromStart: true,
          frame: layout.frameAt(layout.offsetOf(span.start) + dx),
        );
      case _Drag.right:
        controller.resizeText(
          i,
          fromStart: false,
          frame: layout.frameAt(layout.offsetOf(span.end) + dx),
        );
    }
  }
}
