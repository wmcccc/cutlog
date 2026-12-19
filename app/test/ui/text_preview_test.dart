// 預覽上的文字：什麼時候顯示、怎麼疊、點選、拖動、把手、縮放（`docs/archive/04-text.md` 小項 2）。
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/media/text_render.dart';
import 'package:app/ui/text_edit_controller.dart';
import 'package:app/ui/text_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../logic/text_helpers.dart';
import 'text_ui_helpers.dart';

// 兩段共 840 格。甲 60～240（t0）、乙 100～280（t1）、丙 150～330（t2）
final base = put(const TimelineData(clips: [clipA, clipB]), [
  ('甲', 60),
  ('乙', 100),
  ('丙', 150),
]);

void main() {
  group('什麼時候顯示、怎麼疊', () {
    testWidgets('開始那格出現、結束那格消失', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      await lineAt(tester, 59);
      expect(overlayTexts(tester), isEmpty);
      await lineAt(tester, 60);
      expect(overlayTexts(tester), ['甲']);
      await lineAt(tester, 239);
      expect(overlayTexts(tester), ['甲']);
      await lineAt(tester, 240);
      expect(overlayTexts(tester), isEmpty);
    });

    testWidgets('播放中跨過開始和結束也對', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      await lineAt(tester, 40);
      final seen = <int, List<String>>{};
      // 紅線一格一格走過去：控制器的 scrub 就是播放時紅線走的路
      for (final f in [58, 59, 60, 61, 238, 239, 240, 241]) {
        await lineAt(tester, f);
        seen[f] = overlayTexts(tester);
      }
      expect(seen[59], isEmpty);
      expect(seen[60], ['甲']);
      expect(seen[239], ['甲']);
      expect(seen[240], isEmpty);
    });

    testWidgets('三句同時：下面那條軌畫在後面（蓋在上面）', (tester) async {
      await openEditor(tester, texts: base.texts);
      await lineAt(tester, 200);
      expect(overlayTexts(tester), ['甲', '乙', '丙']);
    });

    testWidgets('清單順序跟軌道順序不同時照軌道排', (tester) async {
      await openEditor(tester, texts: base.texts.reversed.toList());
      await lineAt(tester, 200);
      expect(overlayTexts(tester), ['甲', '乙', '丙']);
    });

    testWidgets('超出畫面的部分不畫出來：畫在畫面範圍裡裁掉', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      final overlay = find.byKey(const ValueKey('text-overlay'));
      expect(
        find.ancestor(of: overlay, matching: find.byType(ClipRect)),
        findsWidgets,
      );
      // 裁切範圍就是預覽畫面
      final clip = tester.getRect(
        find.ancestor(of: overlay, matching: find.byType(ClipRect)).first,
      );
      expect(clip, canvasRect(tester));
    });

    testWidgets('草稿不是時間軸裡的文字：預覽照草稿畫', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      await lineAt(tester, 100);
      final c = containerOf(tester);
      final edit = c.read(textEditControllerProvider.notifier);
      edit.select(0);
      edit.previewLook(overlayLooks(tester).single.copyWith(color: 0xFF0000));
      await tester.pump();
      expect(overlayLooks(tester).single.color, 0xFF0000);
      expect(timelineState(tester).texts.single.look.color, 0xFFFFFF);
    });
  });

  group('點選', () {
    testWidgets('點文字選取，出現選取框；點空白處取消選取', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      await lineAt(tester, 100);
      expect(textState(tester).selected, isNull);
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      expect(textState(tester).selected, 0);
      expect(find.byKey(const ValueKey('text-selection-box')), findsOneWidget);
      // 畫面角落（文字框外）
      await tester.tapAt(canvasRect(tester).topLeft + const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(textState(tester).selected, isNull);
      expect(find.byKey(const ValueKey('text-selection-box')), findsNothing);
    });

    testWidgets('點預覽畫面以外的空白處（頁面邊緣）也取消選取、收起面板', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      await lineAt(tester, 100);
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      expect(textState(tester).selected, 0);
      containerOf(tester).read(textEditControllerProvider.notifier).openPanel();
      await tester.pumpAndSettle();
      // 預覽畫面左邊的頁面邊距：不在預覽裡，也不是按鈕
      final canvas = canvasRect(tester);
      expect(canvas.left, greaterThan(8));
      await tester.tapAt(Offset(4, canvas.center.dy));
      await tester.pumpAndSettle();
      expect(textState(tester).selected, isNull);
      expect(textState(tester).panel, isFalse);
      expect(find.byKey(const ValueKey('text-style-panel')), findsNothing);
      expect(find.byKey(const ValueKey('text-selection-box')), findsNothing);
    });

    testWidgets('好幾句疊在一起：選到畫在最上面（看得到）的那句', (tester) async {
      await openEditor(tester, texts: base.texts);
      await lineAt(tester, 200);
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      expect(textState(tester).selected, 2); // 丙在最下面那條軌
    });

    testWidgets('選取文字就沒有選取片段；點片段又換回去', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      await lineAt(tester, 100);
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('clip-cell-0')).first);
      await tester.pumpAndSettle();
      expect(textState(tester).selected, isNull);
    });

    testWidgets('選取的文字，紅線離開它的時間：維持選取，框和把手隱藏；回來再出現', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      await lineAt(tester, 100);
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('text-selection-box')), findsOneWidget);
      await lineAt(tester, 400);
      expect(textState(tester).selected, 0);
      expect(find.byKey(const ValueKey('text-selection-box')), findsNothing);
      expect(find.byKey(const ValueKey('text-handle-corner')), findsNothing);
      await lineAt(tester, 100);
      expect(find.byKey(const ValueKey('text-selection-box')), findsOneWidget);
    });
  });

  group('拖文字位置', () {
    testWidgets('拖動中預覽跟著動、不存；放開存一步；位置是畫面寬高的比例', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      await lineAt(tester, 100);
      final canvas = canvasRect(tester);
      final start = centerOf(tester, const TextLook());
      final saves = store.saved.length;
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(const Offset(10, 0));
      await tester.pump();
      await gesture.moveBy(
        Offset(canvas.width * 0.2 - 10, canvas.height * 0.1),
      );
      await tester.pump();
      // 還沒放開：預覽已經動了，存檔還沒
      expect(overlayLooks(tester).single.x, closeTo(0.7, 0.01));
      expect(overlayLooks(tester).single.y, closeTo(0.6, 0.01));
      expect(store.saved.length, saves);
      await gesture.up();
      await tester.pumpAndSettle();
      final look = timelineState(tester).texts.single.look;
      expect(look.x, closeTo(0.7, 0.01));
      expect(look.y, closeTo(0.6, 0.01));
      expect(store.saved.length, saves + 1);
      // 一步復原回原位
      await tester.tap(find.byKey(const ValueKey('undo')));
      await tester.pumpAndSettle();
      expect(timelineState(tester).texts.single.look.x, 0.5);
    });

    testWidgets('整句拖出畫面：最多到畫面外一個畫面寬高（-1～2），再拖就停住', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      await lineAt(tester, 100);
      final canvas = canvasRect(tester);
      final gesture = await tester.startGesture(
        centerOf(tester, const TextLook()),
      );
      await gesture.moveBy(const Offset(-10, 0));
      await tester.pump();
      await gesture.moveBy(Offset(-canvas.width * 5, -canvas.height * 5));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      final look = timelineState(tester).texts.single.look;
      expect([look.x, look.y], [-1, -1]);
    });

    testWidgets('拖到畫面外後，從文字軌選取按「回到畫面中間」拿回來', (tester) async {
      final out = base.texts.first.copyWith(look: const TextLook(x: -1, y: 2));
      await openEditor(tester, texts: [out]);
      await lineAt(tester, 100);
      await tester.tap(find.byKey(const ValueKey('text-bar-0')));
      await tester.pumpAndSettle();
      expect(textState(tester).selected, 0);
      await press(tester, 'text-center');
      final look = timelineState(tester).texts.single.look;
      expect([look.x, look.y], [0.5, 0.5]);
    });
  });

  group('把手', () {
    testWidgets('右邊把手：框寬跟著拖（左右各一半），放開存一步', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      await lineAt(tester, 100);
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      final canvas = canvasRect(tester);
      final saves = store.saved.length;
      await dragBy(
        tester,
        tester.getCenter(find.byKey(const ValueKey('text-handle-right'))),
        Offset(-canvas.width * 0.1, 0),
      );
      // 右邊往裡縮 0.1 個畫面寬，框寬少 0.2
      expect(
        timelineState(tester).texts.single.look.width,
        closeTo(0.8 - 0.2, 0.02),
      );
      expect(store.saved.length, saves + 1);
    });

    testWidgets('框寬拉到 0.1～1 停住', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      await lineAt(tester, 100);
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      final canvas = canvasRect(tester);
      await dragBy(
        tester,
        tester.getCenter(find.byKey(const ValueKey('text-handle-right'))),
        Offset(-canvas.width, 0),
      );
      expect(timelineState(tester).texts.single.look.width, 0.1);
    });

    testWidgets('框寬變窄，換行數變多', (tester) async {
      final long = base.texts.first.copyWith(text: '今天天氣真好我們一起去海邊玩要不要一起來');
      await openEditor(tester, texts: [long]);
      await lineAt(tester, 100);
      final before = layoutText(long.text, long.look).lines;
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      final canvas = canvasRect(tester);
      await dragBy(
        tester,
        tester.getCenter(find.byKey(const ValueKey('text-handle-right'))),
        Offset(-canvas.width * 0.3, 0),
      );
      final look = timelineState(tester).texts.single.look;
      expect(layoutText(long.text, look).lines, greaterThan(before));
    });

    testWidgets('角落把手：往外拉變大、往裡拉變小，放開存一步', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      await lineAt(tester, 100);
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      final saves = store.saved.length;
      final corner = tester.getCenter(
        find.byKey(const ValueKey('text-handle-corner')),
      );
      await dragBy(tester, corner, const Offset(60, 40));
      final bigger = timelineState(tester).texts.single.look.size;
      expect(bigger, greaterThan(56));
      expect(store.saved.length, saves + 1);

      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      final again = tester.getCenter(
        find.byKey(const ValueKey('text-handle-corner')),
      );
      await dragBy(tester, again, const Offset(-80, -60));
      expect(timelineState(tester).texts.single.look.size, lessThan(bigger));
    });

    testWidgets('大小拉到 8～300 停住', (tester) async {
      await openEditor(tester, texts: base.texts.sublist(0, 1));
      await lineAt(tester, 100);
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      final corner = tester.getCenter(
        find.byKey(const ValueKey('text-handle-corner')),
      );
      await dragBy(tester, corner, const Offset(-3000, -3000));
      expect(timelineState(tester).texts.single.look.size, 8);
    });
  });

  group('預覽換大小', () {
    // 不同大小的螢幕（直的、橫的手機）：畫面大小不同，換行數一樣、文字框照畫面寬等比例縮放
    final text = base.texts.first.copyWith(text: '今天天氣真好我們一起去海邊玩要不要一起來');
    final expectedLines = layoutText(text.text, text.look).lines;

    for (final screen in [
      const Size(800, 1600),
      const Size(420, 900),
      const Size(1600, 800),
    ]) {
      testWidgets('螢幕 ${screen.width.toInt()}×${screen.height.toInt()}', (
        tester,
      ) async {
        await openEditor(tester, texts: [text], screen: screen);
        await lineAt(tester, 100);
        final canvas = canvasRect(tester);
        final paint = tester.widget<CustomPaint>(
          find.byKey(const ValueKey('text-overlay')),
        );
        final painter = paint.painter! as TextOverlayPainter;
        expect(painter.frame.width, closeTo(canvas.width, 0.01));
        expect(painter.frame.height, closeTo(canvas.height, 0.01));
        // 排版永遠用參考寬度，行數跟畫面大小無關
        final layout = layoutText(text.text, text.look);
        expect(layout.lines, expectedLines);
        // 文字框寬度＝框寬 × 畫面寬
        final box = textBoxRect(layout, text.look, canvas.size);
        expect(box.width, closeTo(0.8 * canvas.width, 0.01));
        // 選取框也在同一個位置
        await tester.tapAt(canvas.topLeft + box.center);
        await tester.pumpAndSettle();
        final selection = tester.getRect(
          find.byKey(const ValueKey('text-selection-box')),
        );
        expect(selection.width, closeTo(box.width, 0.5));
        expect(selection.height, closeTo(box.height, 0.5));
      });
    }
  });
}
