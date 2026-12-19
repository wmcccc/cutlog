/// 預覽畫面上的文字：畫出來、點選、拖位置、拖把手（框寬、大小）。
///
/// 拖動時只改草稿（[TextEditController.previewLook]），放開才存一步。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/sequence.dart';
import '../logic/text_item.dart';
import '../logic/timestamp.dart';
import '../logic/text_visibility.dart';
import '../logic/timeline_data.dart';
import '../media/text_render.dart';
import 'capture_times.dart';
import 'font_controller.dart';
import 'font_problem_mark.dart';
import 'import_controller.dart';
import 'sequence_controller.dart';
import 'text_edit_controller.dart';
import 'timeline_controller.dart';

/// 預覽上要畫的一句（[index] 是 `TimelineState.texts` 的第幾句；時間戳是 [stampIndex]）。
/// 預覽上時間戳那一項的編號（文字從 0 起，所以用 -1）。
const int stampIndex = -1;

class TextOverlayItem {
  const TextOverlayItem(this.index, this.text, this.look);

  final int index;
  final String text;
  final TextLook look;

  @override
  bool operator ==(Object other) =>
      other is TextOverlayItem &&
      index == other.index &&
      text == other.text &&
      look == other.look;

  @override
  int get hashCode => Object.hash(index, text, look);
}

/// 照畫的順序畫（後面的蓋在前面）。排版和畫法跟匯出同一套（`text_render.dart`）。
class TextOverlayPainter extends CustomPainter {
  const TextOverlayPainter(this.items, this.frame, [this.fontsRevision = 0]);

  /// 匯入的字型載好（或讀不到）時會變，畫面要重畫（字型不是 [items] 的一部分）。
  final int fontsRevision;

  final List<TextOverlayItem> items;

  /// 預覽畫面的大小；字的大小和位置都照它等比例縮放。
  final Size frame;

  @override
  void paint(Canvas canvas, Size size) {
    for (final item in items) {
      paintTextAt(canvas, item.text, item.look, frame);
    }
  }

  @override
  bool shouldRepaint(TextOverlayPainter old) =>
      old.frame != frame ||
      old.fontsRevision != fontsRevision ||
      old.items.length != items.length ||
      [for (var i = 0; i < items.length; i++) items[i] != old.items[i]]
          .any((changed) => changed);
}

const double _handleSize = 28;
const double _badgeSize = 28;

class TextOverlay extends ConsumerStatefulWidget {
  const TextOverlay({super.key});

  @override
  ConsumerState<TextOverlay> createState() => _TextOverlayState();
}

class _TextOverlayState extends ConsumerState<TextOverlay> {
  // 拖動的狀態放在這裡：拖的時候畫面一直重建，放在 build 裡的變數會被洗掉
  TextLook? _start;
  Offset _total = Offset.zero;

  /// 開始拖那一刻把手的位置（拖的時候把手會跟著動，算大小要用起點）。
  Offset _anchor = Offset.zero;

  /// 剛點過的那一句（300 毫秒內再點一次算點兩下）。
  int? _tappedOnce;
  Timer? _tapTimer;

  @override
  void initState() {
    super.initState();
    // 匯入的字型要讀好才畫得對；開 app 時 main.dart 已經叫過，這裡是保險（叫幾次都只讀一次）
    Future.microtask(
      () => ref.read(fontControllerProvider.notifier).ensureLoaded(),
    );
  }

  @override
  void dispose() {
    _tapTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shownNow = ref.watch(
      sequenceControllerProvider.select((s) => s.shownFrame),
    );
    final playingNow = ref.watch(
      sequenceControllerProvider.select((s) => s.playing),
    );
    final (clips, texts, stamp) = ref.watch(
      timelineControllerProvider.select((s) => (s.clips, s.texts, s.timestamp)),
    );
    // 播放中字提早 2 格，補 Flutter 重畫文字的延遲（見 textLeadFrame）
    var frame = shownNow;
    if (playingNow && clips.isNotEmpty) {
      final seq = Sequence(clips);
      final at = seq.locate(shownNow).index;
      frame = textLeadFrame(
        shownNow,
        playing: true,
        segmentEnd: at + 1 < clips.length
            ? seq.startOf(at + 1)
            : seq.totalFrames,
      );
    }
    final times = ref.watch(captureTimesProvider);
    final edit = ref.watch(textEditControllerProvider);
    final fontState = ref.watch(fontControllerProvider);
    final fontsRevision = Object.hash(
      fontState.loaded,
      fontState.fonts.length,
      Object.hashAll(fontState.problems.keys),
    );
    final fontController = ref.read(fontControllerProvider.notifier);
    final data = TimelineData(clips: clips, texts: texts);
    final shown = textsShownAt(data, frame);
    final selected = edit.selected;
    // 時間戳畫在所有文字上面：這一格落在哪一段、那段有時間就畫
    final cue = timestampCues(clips, times, enabled: stamp.enabled)
        .where(
          (c) =>
              c.status == StampStatus.shown &&
              frame >= c.start &&
              frame < c.end,
        )
        .firstOrNull;
    bool isSelected(TextOverlayItem item) =>
        item.index == stampIndex ? edit.stamp : item.index == selected;
    final items = [
      for (final i in shown)
        TextOverlayItem(
          i,
          // 樣式編輯中用 ⌨ 改的字還沒存，預覽先照草稿畫
          i == selected && edit.draftText != null
              ? edit.draftText!
              : texts[i].text,
          i == selected && edit.draft != null ? edit.draft! : texts[i].look,
        ),
      if (cue != null)
        TextOverlayItem(
          stampIndex,
          cue.label,
          edit.stamp && edit.draft != null ? edit.draft! : stamp.look,
        ),
    ];
    final controller = ref.read(textEditControllerProvider.notifier);

    return ClipRect(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          Rect boxOf(TextOverlayItem item) =>
              textBoxRect(layoutText(item.text, item.look), item.look, size);
          return Stack(
            fit: StackFit.expand,
            children: [
              // 最底下：點空白處取消選取（跟整個剪輯頁的規則一樣；
              // 樣式編輯中先照 ✓ 存起來）
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    unawaited(controller.tapBlank());
                    ref.read(importControllerProvider.notifier).reset();
                  },
                ),
              ),
              IgnorePointer(
                child: CustomPaint(
                  key: const ValueKey('text-overlay'),
                  size: size,
                  painter: TextOverlayPainter(items, size, fontsRevision),
                ),
              ),
              // 每句一個點得到的框，後畫的在上面，點下去選到看得到的那句
              for (final item in items)
                _hitBox(
                  controller,
                  item,
                  boxOf(item),
                  size,
                  selected: isSelected(item),
                ),
              // 字型不能用的那句：旁邊標紅「!」（預覽暫時用思源黑體畫）
              for (final item in items)
                if (fontController.markFor(item.look.font) case final problem?)
                  Positioned(
                    left: boxOf(item).left,
                    top: boxOf(item).top,
                    child: FontProblemMark(
                      key: ValueKey('font-problem-${item.index}'),
                      what: item.index == stampIndex
                          ? '時間戳'
                          : '第 ${item.index + 1} 句文字',
                      problem: problem,
                    ),
                  ),
              for (final item in items)
                if (isSelected(item)) ...[
                  ..._handles(controller, item, boxOf(item), size),
                  _deleteBadge(controller, boxOf(item), size),
                ],
            ],
          );
        },
      ),
    );
  }

  Widget _hitBox(
    TextEditController controller,
    TextOverlayItem item,
    Rect rect,
    Size frame, {
    required bool selected,
  }) {
    final isStamp = item.index == stampIndex;
    return Positioned.fromRect(
      rect: rect,
      child: GestureDetector(
        key: ValueKey(isStamp ? 'stamp-hit' : 'text-hit-${item.index}'),
        behavior: HitTestBehavior.opaque,
        // 單擊馬上選取（不等雙擊判斷的 300 毫秒）；300 毫秒內在同一句再點一下＝點兩下改字
        // （時間戳不能改字，點兩下也只是選取）
        onTap: () {
          if (isStamp) {
            unawaited(controller.selectStampItem());
            return;
          }
          unawaited(controller.selectItem(item.index));
          if (_tappedOnce == item.index) {
            _tapTimer?.cancel();
            _tappedOnce = null;
            controller.startEdit();
            return;
          }
          _tappedOnce = item.index;
          _tapTimer?.cancel();
          _tapTimer = Timer(
            const Duration(milliseconds: 300),
            () => _tappedOnce = null,
          );
        },
        // 從手指按下就開始算位移（預設會丟掉超過門檻之前那一小段，拖起來會卡一下）
        dragStartBehavior: DragStartBehavior.down,
        onPanStart: (_) {
          final now = ref.read(textEditControllerProvider);
          final current = isStamp ? now.stamp : item.index == now.selected;
          if (ref.read(textStyleOpenProvider) && !current) {
            // 樣式編輯中碰到別句：先把前一句存起來換選這句，這次不拖
            unawaited(
              isStamp
                  ? controller.selectStampItem()
                  : controller.selectItem(item.index),
            );
            _start = null;
            return;
          }
          if (isStamp) {
            controller.selectStamp();
          } else {
            controller.select(item.index);
          }
          _start = item.look;
          _total = Offset.zero;
        },
        onPanUpdate: (d) {
          final from = _start;
          if (from == null) return;
          _total += d.delta;
          controller.previewLook(
            from.copyWith(
              x: from.x + _total.dx / frame.width,
              y: from.y + _total.dy / frame.height,
            ),
          );
        },
        onPanEnd: (_) {
          _start = null;
          controller.commitLook();
        },
        onPanCancel: () {
          _start = null;
          controller.cancelLook();
        },
        child: selected
            ? DecoratedBox(
                key: ValueKey(
                  isStamp ? 'stamp-selection-box' : 'text-selection-box',
                ),
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.amber, width: 2),
                ),
              )
            : const SizedBox.expand(),
      ),
    );
  }

  /// 框左上角的紅色 ✕：點一下刪掉這句（可復原）。文字貼著畫面邊緣時往裡移，
  /// 不然會被裁掉點不到。
  Widget _deleteBadge(TextEditController controller, Rect rect, Size frame) {
    const r = _badgeSize / 2;
    final x = rect.left.clamp(r, math.max(r, frame.width - r));
    final y = rect.top.clamp(r, math.max(r, frame.height - r));
    return Positioned(
      left: x - r,
      top: y - r,
      width: _badgeSize,
      height: _badgeSize,
      child: GestureDetector(
        key: const ValueKey('text-delete-badge'),
        behavior: HitTestBehavior.opaque,
        onTap: () => unawaited(controller.deleteSelected()),
        child: const DecoratedBox(
          decoration: BoxDecoration(
            color: Color(0xFFE53935),
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.close, color: Colors.white, size: 20),
        ),
      ),
    );
  }

  List<Widget> _handles(
    TextEditController controller,
    TextOverlayItem item,
    Rect rect,
    Size frame,
  ) {
    Widget handle(
      String key,
      Offset at, {
      required void Function(TextLook start, Offset total, Offset from) update,
    }) {
      return Positioned(
        left: at.dx - _handleSize / 2,
        top: at.dy - _handleSize / 2,
        width: _handleSize,
        height: _handleSize,
        child: GestureDetector(
          key: ValueKey(key),
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onPanStart: (_) {
            _start = item.look;
            _total = Offset.zero;
            _anchor = at;
          },
          onPanUpdate: (d) {
            final from = _start;
            if (from == null) return;
            _total += d.delta;
            update(from, _total, _anchor);
          },
          onPanEnd: (_) {
            _start = null;
            controller.commitLook();
          },
          onPanCancel: () {
            _start = null;
            controller.cancelLook();
          },
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.amber,
              shape: key == 'text-handle-corner'
                  ? BoxShape.rectangle
                  : BoxShape.circle,
              border: Border.all(color: Colors.black54),
            ),
          ),
        ),
      );
    }

    final center = rect.center;
    return [
      // 左右把手：框寬照拖的距離變，兩邊各一半（中心不動）
      handle(
        'text-handle-left',
        Offset(rect.left, center.dy),
        update: (start, total, _) => controller.previewLook(
          start.copyWith(width: start.width - 2 * total.dx / frame.width),
        ),
      ),
      handle(
        'text-handle-right',
        Offset(rect.right, center.dy),
        update: (start, total, _) => controller.previewLook(
          start.copyWith(width: start.width + 2 * total.dx / frame.width),
        ),
      ),
      // 角落把手：沿著「從中心往角落」的方向，往外拉變大、往裡拉變小
      handle(
        'text-handle-corner',
        rect.bottomRight,
        update: (start, total, from) {
          final out = from - center;
          final length = out.distance;
          if (length == 0) return;
          final along =
              ((from + total - center).dx * out.dx +
                  (from + total - center).dy * out.dy) /
              length;
          controller.previewLook(
            start.copyWith(
              size: math
                  .max(minTextSize.toDouble(), start.size * along / length)
                  .round(),
            ),
          );
        },
      ),
    ];
  }
}
