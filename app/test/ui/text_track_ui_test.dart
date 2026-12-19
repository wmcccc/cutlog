// 時間軸上的文字軌：位置、點選、拖整條、拖兩邊（`docs/archive/04-text.md` 小項 2）。
import 'package:app/logic/timeline_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../logic/text_helpers.dart';
import 'text_ui_helpers.dart';

// 兩段共 840 格（1 格畫 1 點）。甲 60～240（t0）、乙 100～280（t1）、丙 150～330（t2）
final three = put(const TimelineData(clips: [clipA, clipB]), [
  ('甲', 60),
  ('乙', 100),
  ('丙', 150),
]);

Finder bar(int i) => find.byKey(ValueKey('text-bar-$i'));

List<String> spansNow(WidgetTester tester) => spans(timelineState(tester).data);

void main() {
  group('顯示', () {
    testWidgets('沒有文字：沒有文字軌', (tester) async {
      await openEditor(tester);
      expect(find.byKey(const ValueKey('text-track')), findsNothing);
    });

    testWidgets('每條軌一排，在片段那一排下面；條上寫開頭幾個字', (tester) async {
      await openEditor(tester, texts: three.texts);
      final strip = tester.getRect(find.byKey(const ValueKey('clip-strip')));
      expect(tester.getTopLeft(bar(0)).dy, greaterThanOrEqualTo(strip.bottom));
      expect(
        tester.getTopLeft(bar(1)).dy,
        greaterThan(tester.getTopLeft(bar(0)).dy),
      );
      expect(
        tester.getTopLeft(bar(2)).dy,
        greaterThan(tester.getTopLeft(bar(1)).dy),
      );
      expect(find.descendant(of: bar(0), matching: find.text('甲')), findsOne);
    });

    testWidgets('長度和位置：1 格 1 點，甲 180 寬、乙比甲晚 40 格', (tester) async {
      await openEditor(tester, texts: three.texts);
      expect(tester.getSize(bar(0)).width, 180);
      expect(tester.getTopLeft(bar(1)).dx - tester.getTopLeft(bar(0)).dx, 40);
    });

    testWidgets('跟著紅線走：紅線移 100 格，條往左移 100 點', (tester) async {
      await openEditor(tester, texts: three.texts);
      final before = tester.getTopLeft(bar(0)).dx;
      await lineAt(tester, 100);
      expect(tester.getTopLeft(bar(0)).dx, closeTo(before - 100, 1));
    });

    testWidgets('超過 3 條軌：可以上下捲到最下面那條', (tester) async {
      final four = put(three, [('丁', 170)]);
      expect(four.texts.map((t) => t.track), [0, 1, 2, 3]);
      await openEditor(tester, texts: four.texts);
      final scroll = find.byKey(const ValueKey('text-track-scroll'));
      final view = tester.state<ScrollableState>(
        find.descendant(of: scroll, matching: find.byType(Scrollable)),
      );
      expect(view.position.maxScrollExtent, greaterThan(0));
      await tester.drag(scroll, const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(view.position.pixels, view.position.maxScrollExtent);
    });

    testWidgets('3 條以內：不用捲', (tester) async {
      await openEditor(tester, texts: three.texts);
      final view = tester.state<ScrollableState>(
        find.descendant(
          of: find.byKey(const ValueKey('text-track-scroll')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(view.position.maxScrollExtent, 0);
    });

    testWidgets('選取的文字條有選取的樣子', (tester) async {
      await openEditor(tester, texts: three.texts);
      await tester.tap(bar(1));
      await tester.pumpAndSettle();
      expect(textState(tester).selected, 1);
      expect(find.byKey(const ValueKey('text-bar-selected-1')), findsOne);
      expect(find.byKey(const ValueKey('text-bar-selected-0')), findsNothing);
    });
  });

  group('點選', () {
    testWidgets('紅線不在這句的時間裡：選取並跳到開頭', (tester) async {
      await openEditor(tester, texts: three.texts);
      await lineAt(tester, 500);
      await tester.tap(bar(0));
      await tester.pumpAndSettle();
      expect(textState(tester).selected, 0);
      expect(playhead(tester), 60);
    });

    testWidgets('紅線已經在這句裡：選取、紅線不動', (tester) async {
      await openEditor(tester, texts: three.texts);
      await lineAt(tester, 200);
      await tester.tap(bar(0));
      await tester.pumpAndSettle();
      expect(textState(tester).selected, 0);
      expect(playhead(tester), 200);
    });

    testWidgets('點文字條也會取消選取片段', (tester) async {
      await openEditor(tester, texts: three.texts);
      await tester.tap(find.byKey(const ValueKey('clip-cell-0')).first);
      await tester.pumpAndSettle();
      await tester.tap(bar(0));
      await tester.pumpAndSettle();
      expect(textState(tester).selected, 0);
      expect(
        find.byKey(const ValueKey('trim-left')),
        findsNothing,
        reason: '片段的把手不能還開著',
      );
    });
  });

  group('拖整條', () {
    testWidgets('拖 50 格：放開才存，存一步，復原回原位', (tester) async {
      await openEditor(tester, texts: three.texts.sublist(0, 1));
      final saves = store.saved.length;
      final gesture = await tester.startGesture(tester.getCenter(bar(0)));
      await gesture.moveBy(const Offset(10, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      // 拖動中：條畫在新位置，存檔還沒動
      expect(store.saved.length, saves);
      expect(spansNow(tester), ['甲 60-240 t0']);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(spansNow(tester), ['甲 110-290 t0']);
      expect(store.saved.length, saves + 1);
      await press(tester, 'undo');
      expect(spansNow(tester), ['甲 60-240 t0']);
    });

    testWidgets('往左拖過頭：停在 0', (tester) async {
      await openEditor(tester, texts: three.texts.sublist(0, 1));
      await dragBy(tester, tester.getCenter(bar(0)), const Offset(-400, 0));
      expect(spansNow(tester), ['甲 0-180 t0']);
    });

    testWidgets('往右拖過頭：停在片尾（長度不變）', (tester) async {
      await openEditor(tester, texts: three.texts.sublist(0, 1));
      await dragBy(tester, tester.getCenter(bar(0)), const Offset(2000, 0));
      expect(spansNow(tester), ['甲 660-840 t0']);
    });

    testWidgets('同一條軌有別句：拖到撞到就停住', (tester) async {
      final two = put(const TimelineData(clips: [clipA, clipB]), [
        ('前', 0),
      ]).addText(300, text: '後');
      expect(two.texts.map((t) => t.track), [0, 0]);
      await openEditor(tester, texts: two.texts);
      await dragBy(tester, tester.getCenter(bar(1)), const Offset(-200, 0));
      expect(spansNow(tester), ['前 0-180 t0', '後 180-360 t0']);
    });
  });

  group('拖兩邊', () {
    testWidgets('拖右邊 +30 格：長度變 210', (tester) async {
      await openEditor(tester, texts: three.texts.sublist(0, 1));
      final right = find.byKey(const ValueKey('text-bar-right-0'));
      await dragBy(tester, tester.getCenter(right), const Offset(30, 0));
      expect(spansNow(tester), ['甲 60-270 t0']);
    });

    testWidgets('拖左邊 -20 格：開始提早 20 格', (tester) async {
      await openEditor(tester, texts: three.texts.sublist(0, 1));
      final left = find.byKey(const ValueKey('text-bar-left-0'));
      await dragBy(tester, tester.getCenter(left), const Offset(-20, 0));
      expect(spansNow(tester), ['甲 40-240 t0']);
    });

    testWidgets('最短 6 格：右邊拉過頭停在 6 格', (tester) async {
      await openEditor(tester, texts: three.texts.sublist(0, 1));
      final right = find.byKey(const ValueKey('text-bar-right-0'));
      await dragBy(tester, tester.getCenter(right), const Offset(-500, 0));
      expect(spansNow(tester), ['甲 60-66 t0']);
    });

    testWidgets('放開才存一步，拖動中不存', (tester) async {
      await openEditor(tester, texts: three.texts.sublist(0, 1));
      final saves = store.saved.length;
      final right = find.byKey(const ValueKey('text-bar-right-0'));
      final gesture = await tester.startGesture(tester.getCenter(right));
      await gesture.moveBy(const Offset(10, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump();
      expect(store.saved.length, saves);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(store.saved.length, saves + 1);
    });

    testWidgets('右邊拉到片尾：停在片尾', (tester) async {
      await openEditor(tester, texts: three.texts.sublist(0, 1));
      final right = find.byKey(const ValueKey('text-bar-right-0'));
      await dragBy(tester, tester.getCenter(right), const Offset(3000, 0));
      expect(spansNow(tester), ['甲 60-840 t0']);
    });
  });
}
