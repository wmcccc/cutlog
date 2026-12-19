// 文字的按鈕列、打字視窗、樣式編輯（照 InShot：✓ 才存、✕ 全部還原）
// （`docs/archive/04-text.md` 小項 2）。
import 'package:app/logic/text_color.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/ui/sequence_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../logic/text_helpers.dart';
import 'text_ui_helpers.dart';

final one = put(const TimelineData(clips: [clipA, clipB]), [('甲', 60)]);

Finder key(String k) => find.byKey(ValueKey(k));

/// 開剪輯頁、紅線放在甲裡面、點一下選取它。
Future<void> openSelected(WidgetTester tester) async {
  await openEditor(tester, texts: one.texts);
  await lineAt(tester, 100);
  await tester.tapAt(centerOf(tester, const TextLook()));
  await tester.pumpAndSettle();
}

/// 選取後按「樣式」，進樣式編輯。
Future<void> openStyle(WidgetTester tester) async {
  await openSelected(tester);
  await press(tester, 'text-style');
}

TextLook look(WidgetTester tester) => timelineState(tester).texts.single.look;

Future<void> typeAndDone(WidgetTester tester, String text) async {
  await tester.enterText(key('text-edit-field'), text);
  await tester.pump();
  await tester.tap(key('text-edit-done'));
  await tester.pumpAndSettle();
}

/// 預覽現在畫的（草稿）顏色。
int shownColor(WidgetTester tester) => overlayLooks(tester).single.color;

void main() {
  group('按「文字」鈕', () {
    testWidgets('沒有片段：按鈕不能按', (tester) async {
      await openEditor(tester, clips: const []);
      expect(enabled(tester, 'text-add'), isFalse);
    });

    testWidgets('有片段：按下去開打字視窗；打完按完成，從紅線那格加 3 秒、選取它', (tester) async {
      await openEditor(tester);
      await lineAt(tester, 100);
      expect(enabled(tester, 'text-add'), isTrue);
      await press(tester, 'text-add');
      expect(key('text-edit-field'), findsOneWidget);
      await typeAndDone(tester, '哈囉');
      expect(spans(timelineState(tester).data), ['哈囉 100-280 t0']);
      expect(textState(tester).selected, 0);
      expect(key('text-edit-field'), findsNothing);
    });

    testWidgets('什麼都沒打就完成：沒有加，沒有復原紀錄', (tester) async {
      await openEditor(tester);
      await press(tester, 'text-add');
      await typeAndDone(tester, '');
      expect(timelineState(tester).texts, isEmpty);
      expect(timelineState(tester).canUndo, isFalse);
    });

    testWidgets('按取消：沒有加', (tester) async {
      await openEditor(tester);
      await press(tester, 'text-add');
      await tester.enterText(key('text-edit-field'), '不要');
      await press(tester, 'text-edit-cancel');
      expect(timelineState(tester).texts, isEmpty);
      expect(key('text-edit-field'), findsNothing);
    });

    testWidgets('播放中按：先暫停', (tester) async {
      await openEditor(tester);
      final seq = containerOf(tester).read(sequenceControllerProvider.notifier);
      await seq.toggle();
      await settle(tester);
      expect(
        containerOf(tester).read(sequenceControllerProvider).playing,
        isTrue,
      );
      await tester.tap(key('text-add'));
      await settle(tester);
      expect(
        containerOf(tester).read(sequenceControllerProvider).playing,
        isFalse,
      );
    });

    testWidgets('自己按的換行可以打：多行輸入', (tester) async {
      await openEditor(tester);
      await press(tester, 'text-add');
      await typeAndDone(tester, '第一行\n第二行');
      expect(timelineState(tester).texts.single.text, '第一行\n第二行');
    });
  });

  group('選取後的按鈕', () {
    testWidgets('沒選取：沒有這排按鈕', (tester) async {
      await openEditor(tester, texts: one.texts);
      for (final k in [
        'text-edit',
        'text-style',
        'text-center',
        'text-delete',
      ]) {
        expect(key(k), findsNothing, reason: k);
      }
    });

    testWidgets('選取後出現編輯、樣式、回到畫面中間、刪除', (tester) async {
      await openSelected(tester);
      for (final k in [
        'text-edit',
        'text-style',
        'text-center',
        'text-delete',
      ]) {
        expect(key(k), findsOneWidget, reason: k);
      }
    });

    testWidgets('編輯：打字視窗帶出原本的字，改完存檔；一步復原', (tester) async {
      await openSelected(tester);
      await press(tester, 'text-edit');
      expect(
        tester.widget<TextField>(key('text-edit-field')).controller!.text,
        '甲',
      );
      await typeAndDone(tester, '新');
      expect(timelineState(tester).texts.single.text, '新');
      await press(tester, 'undo');
      expect(timelineState(tester).texts.single.text, '甲');
    });

    testWidgets('點兩下文字也能改字', (tester) async {
      await openEditor(tester, texts: one.texts);
      await lineAt(tester, 100);
      final at = centerOf(tester, const TextLook());
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(key('text-edit-field'), findsOneWidget);
    });

    testWidgets('編輯時把字清空按完成：刪掉這句，可以復原', (tester) async {
      await openSelected(tester);
      await press(tester, 'text-edit');
      await typeAndDone(tester, '');
      expect(timelineState(tester).texts, isEmpty);
      expect(textState(tester).selected, isNull);
      await press(tester, 'undo');
      expect(timelineState(tester).texts, hasLength(1));
    });

    testWidgets('刪除：刪掉選取的那句，可以復原', (tester) async {
      await openSelected(tester);
      await press(tester, 'text-delete');
      expect(timelineState(tester).texts, isEmpty);
      await press(tester, 'undo');
      expect(timelineState(tester).texts, hasLength(1));
    });

    testWidgets('回到畫面中間', (tester) async {
      final out = one.texts.first.copyWith(look: const TextLook(x: -1, y: 2));
      await openEditor(tester, texts: [out]);
      await tester.tap(key('text-bar-0'));
      await tester.pumpAndSettle();
      await press(tester, 'text-center');
      expect([look(tester).x, look(tester).y], [0.5, 0.5]);
    });
  });

  group('樣式編輯：整個版面', () {
    testWidgets('按「樣式」：工具列取代時間軸和那排按鈕，預覽還在；其他剪輯按鈕停用', (tester) async {
      await openStyle(tester);
      expect(key('text-style-panel'), findsOneWidget);
      for (final k in [
        'style-cancel',
        'style-keyboard',
        'style-tab-color',
        'style-tab-layout',
        'style-confirm',
      ]) {
        expect(key(k), findsOneWidget, reason: k);
      }
      expect(key('clip-strip'), findsNothing);
      expect(key('text-track'), findsNothing);
      expect(key('text-edit'), findsNothing, reason: '下方那排按鈕藏起來');
      expect(key('sequence-canvas'), findsOneWidget);
      for (final k in ['undo', 'redo', 'split', 'text-add']) {
        expect(enabled(tester, k), isFalse, reason: '$k 編輯中停用');
      }
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '從相簿匯入'))
            .onPressed,
        isNull,
      );
    });

    testWidgets('✓：收起、回到時間軸、還選著；存一步', (tester) async {
      await openStyle(tester);
      final saves = store.saved.length;
      await press(tester, 'swatch-FF1744');
      expect(store.saved.length, saves, reason: '編輯中不存');
      await press(tester, 'style-confirm');
      expect(key('text-style-panel'), findsNothing);
      expect(key('clip-strip'), findsOneWidget);
      expect(textState(tester).selected, 0);
      expect(store.saved.length, saves + 1);
      expect(look(tester).color, 0xFF1744);
      expect(enabled(tester, 'undo'), isTrue, reason: '收起後剪輯按鈕恢復');
    });

    testWidgets('✕：全部還原，沒存檔；還選著', (tester) async {
      await openStyle(tester);
      final saves = store.saved.length;
      await press(tester, 'swatch-FF1744');
      await press(tester, 'style-tab-layout');
      await tester.drag(key('size-slider'), const Offset(300, 0));
      await tester.pumpAndSettle();
      await press(tester, 'style-cancel');
      expect(key('text-style-panel'), findsNothing);
      expect(look(tester), const TextLook());
      expect(overlayLooks(tester).single, const TextLook());
      expect(store.saved.length, saves);
      expect(textState(tester).selected, 0);
    });

    testWidgets('顏色、陰影、大小、拖把手混著改：✓ 只存一步，復原一次全部退回', (tester) async {
      await openStyle(tester);
      await press(tester, 'swatch-FF1744');
      await press(tester, 'color-sub-shadow');
      await tester.drag(key('shadow-x'), const Offset(100, 0));
      await tester.pumpAndSettle();
      await press(tester, 'style-tab-layout');
      await press(tester, 'align-button');
      await dragBy(
        tester,
        tester.getCenter(key('text-handle-corner')),
        const Offset(40, 30),
      );
      expect(textState(tester).draft, isNotNull);
      expect(look(tester), const TextLook(), reason: '還沒按 ✓，時間軸沒變');
      final saves = store.saved.length;
      await press(tester, 'style-confirm');
      expect(store.saved.length, saves + 1);
      expect(look(tester).color, 0xFF1744);
      await press(tester, 'undo');
      expect(look(tester), const TextLook());
    });

    testWidgets('什麼都沒改就按 ✓：不存、沒有多一步復原', (tester) async {
      await openStyle(tester);
      final saves = store.saved.length;
      final undoable = timelineState(tester).canUndo;
      await press(tester, 'style-confirm');
      expect(store.saved.length, saves);
      expect(timelineState(tester).canUndo, undoable);
    });

    testWidgets('點預覽上的空白處：照 ✓ 存起來，取消選取、回到時間軸', (tester) async {
      await openStyle(tester);
      await press(tester, 'swatch-FF1744');
      await tester.tapAt(canvasRect(tester).topLeft + const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(key('text-style-panel'), findsNothing);
      expect(textState(tester).selected, isNull);
      expect(look(tester).color, 0xFF1744);
    });

    testWidgets('點頁面邊緣的空白處：同上', (tester) async {
      await openStyle(tester);
      await press(tester, 'swatch-FF1744');
      await tester.tapAt(Offset(3, canvasRect(tester).center.dy));
      await tester.pumpAndSettle();
      expect(key('text-style-panel'), findsNothing);
      expect(textState(tester).selected, isNull);
      expect(look(tester).color, 0xFF1744);
    });

    testWidgets('手機返回鍵：等於 ✕，留在剪輯頁', (tester) async {
      await openStyle(tester);
      await press(tester, 'swatch-FF1744');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(key('text-style-panel'), findsNothing);
      expect(look(tester), const TextLook());
      expect(key('undo'), findsOneWidget, reason: '還在剪輯頁');
      expect(textState(tester).selected, 0);
    });

    testWidgets('✓ 存檔失敗：面板上顯示完整錯誤，面板和草稿留著，排除後可再按', (tester) async {
      await openStyle(tester);
      await press(tester, 'swatch-FF1744');
      store.saveError = StateError('磁碟滿了');
      await press(tester, 'style-confirm');
      expect(find.textContaining('磁碟滿了'), findsWidgets);
      expect(key('text-style-panel'), findsOneWidget);
      expect(look(tester).color, 0xFFFFFF);
      expect(shownColor(tester), 0xFF1744, reason: '草稿還在');
      store.saveError = null;
      await press(tester, 'style-confirm');
      expect(look(tester).color, 0xFF1744);
      expect(key('text-style-panel'), findsNothing);
    });

    testWidgets('紅線離開文字的時間：面板和草稿留著，框隱藏，回來後 ✓ 照存', (tester) async {
      await openStyle(tester);
      await press(tester, 'swatch-FF1744');
      await lineAt(tester, 400);
      expect(key('text-style-panel'), findsOneWidget);
      expect(overlayTexts(tester), isEmpty);
      expect(key('text-selection-box'), findsNothing);
      await lineAt(tester, 100);
      expect(shownColor(tester), 0xFF1744);
      await press(tester, 'style-confirm');
      expect(look(tester).color, 0xFF1744);
    });

    testWidgets('編輯中點另一句：前一句照 ✓ 存，換選新的那句', (tester) async {
      final two = put(const TimelineData(clips: [clipA, clipB]), [
        ('甲', 60),
        ('乙', 60),
      ]);
      final top = two.texts[0].copyWith(look: const TextLook(y: 0.2));
      final bottom = two.texts[1].copyWith(look: const TextLook(y: 0.8));
      await openEditor(tester, texts: [top, bottom]);
      await lineAt(tester, 100);
      await tester.tapAt(centerOf(tester, const TextLook(y: 0.2)));
      await tester.pumpAndSettle();
      await press(tester, 'text-style');
      await press(tester, 'swatch-FF1744');
      await tester.tapAt(centerOf(tester, const TextLook(y: 0.8)));
      await tester.pumpAndSettle();
      expect(timelineState(tester).texts[0].look.color, 0xFF1744);
      expect(textState(tester).selected, 1);
      expect(key('text-style-panel'), findsNothing);
    });

    testWidgets('編輯中拖文字、拖把手：放開不存，一直是草稿', (tester) async {
      await openStyle(tester);
      final saves = store.saved.length;
      await dragBy(
        tester,
        tester.getCenter(key('text-hit-0')),
        const Offset(0, 60),
      );
      expect(store.saved.length, saves);
      expect(textState(tester).draft!.y, greaterThan(0.5));
      await dragBy(
        tester,
        tester.getCenter(key('text-handle-right')),
        const Offset(30, 0),
      );
      expect(store.saved.length, saves);
      await press(tester, 'style-confirm');
      expect(look(tester).y, greaterThan(0.5));
      expect(look(tester).width, greaterThan(0.8));
    });
  });

  group('打字（⌨）', () {
    testWidgets('編輯中按 ⌨：帶出原本的字；改完預覽馬上變，時間軸還沒變；✓ 才存', (tester) async {
      await openStyle(tester);
      await press(tester, 'style-keyboard');
      expect(
        tester.widget<TextField>(key('text-edit-field')).controller!.text,
        '甲',
      );
      await typeAndDone(tester, '你好');
      expect(overlayTexts(tester), ['你好']);
      expect(timelineState(tester).texts.single.text, '甲');
      expect(key('text-style-panel'), findsOneWidget, reason: '改完回到樣式編輯');
      await press(tester, 'style-confirm');
      expect(timelineState(tester).texts.single.text, '你好');
    });

    testWidgets('再按 ⌨：帶出改過的字', (tester) async {
      await openStyle(tester);
      await press(tester, 'style-keyboard');
      await typeAndDone(tester, '你好');
      await press(tester, 'style-keyboard');
      expect(
        tester.widget<TextField>(key('text-edit-field')).controller!.text,
        '你好',
      );
    });

    testWidgets('改字後按 ✕：字也還原', (tester) async {
      await openStyle(tester);
      await press(tester, 'style-keyboard');
      await typeAndDone(tester, '你好');
      await press(tester, 'style-cancel');
      expect(timelineState(tester).texts.single.text, '甲');
      expect(overlayTexts(tester), ['甲']);
    });

    testWidgets('改字加改樣式再 ✓：一步，復原一次都回去', (tester) async {
      await openStyle(tester);
      await press(tester, 'swatch-FF1744');
      await press(tester, 'style-keyboard');
      await typeAndDone(tester, '你好');
      await press(tester, 'style-confirm');
      expect(timelineState(tester).texts.single.text, '你好');
      await press(tester, 'undo');
      expect(timelineState(tester).texts.single.text, '甲');
      expect(look(tester).color, 0xFFFFFF);
    });

    testWidgets('改成空的再 ✓：刪掉這句，可以復原', (tester) async {
      await openStyle(tester);
      await press(tester, 'style-keyboard');
      await typeAndDone(tester, '  ');
      await press(tester, 'style-confirm');
      expect(timelineState(tester).texts, isEmpty);
      expect(key('text-style-panel'), findsNothing);
      await press(tester, 'undo');
      expect(timelineState(tester).texts.single.text, '甲');
    });

    testWidgets('取消打字視窗：什麼都不變，面板還在', (tester) async {
      await openStyle(tester);
      await press(tester, 'style-keyboard');
      await tester.enterText(key('text-edit-field'), '不要');
      await press(tester, 'text-edit-cancel');
      expect(overlayTexts(tester), ['甲']);
      expect(key('text-style-panel'), findsOneWidget);
    });
  });

  group('顏色頁：文本', () {
    testWidgets('點色塊：預覽馬上變、還沒存；選中的色塊有打勾', (tester) async {
      await openStyle(tester);
      final saves = store.saved.length;
      expect(
        find.descendant(
          of: key('swatch-FFFFFF'),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
        reason: '一開始白色被選著',
      );
      await press(tester, 'swatch-FF1744');
      expect(shownColor(tester), 0xFF1744);
      expect(look(tester).color, 0xFFFFFF);
      expect(store.saved.length, saves);
      expect(
        find.descendant(
          of: key('swatch-FF1744'),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: key('swatch-FFFFFF'),
          matching: find.byIcon(Icons.check),
        ),
        findsNothing,
      );
    });

    testWidgets('色塊一排可以左右滑，滑的時候不會誤點成選色', (tester) async {
      await openStyle(tester);
      final last = key('swatch-311B92');
      final width = tester.view.physicalSize.width;
      expect(tester.getCenter(last).dx, greaterThan(width));
      await tester.drag(key('swatch-row'), const Offset(-2000, 0));
      await tester.pumpAndSettle();
      expect(tester.getCenter(last).dx, lessThan(width));
      expect(shownColor(tester), 0xFFFFFF, reason: '只是滑，沒選到顏色');
    });
  });

  group('調色盤頁（點彩虹方塊進來）', () {
    Future<void> openPalette(WidgetTester tester, {String? swatch}) async {
      await openStyle(tester);
      if (swatch != null) await press(tester, swatch);
      await press(tester, 'palette-open');
    }

    ({double h, double s, double v}) shownHsv(WidgetTester tester) =>
        rgbToHsv(shownColor(tester));

    testWidgets('進來：選色區、色條，上面 ✕ ✓；原本的工具列換掉', (tester) async {
      await openPalette(tester);
      for (final k in [
        'color-square',
        'hue-bar',
        'palette-cancel',
        'palette-confirm',
      ]) {
        expect(key(k), findsOneWidget, reason: k);
      }
      expect(key('style-confirm'), findsNothing);
      expect(key('swatch-FF1744'), findsNothing);
    });

    testWidgets('圓圈停在目前顏色的位置，色條的拉環停在目前的色相', (tester) async {
      await openPalette(tester, swatch: 'swatch-FF1744');
      final hsv = rgbToHsv(0xFF1744);
      final square = tester.getRect(key('color-square'));
      final thumb = tester.getCenter(key('square-thumb'));
      expect(thumb.dx, closeTo(square.left + hsv.s * square.width, 1.5));
      expect(thumb.dy, closeTo(square.top + (1 - hsv.v) * square.height, 1.5));
      final bar = tester.getRect(key('hue-bar'));
      expect(
        tester.getCenter(key('hue-thumb')).dx,
        closeTo(bar.left + hsv.h / 360 * bar.width, 1.5),
      );
    });

    testWidgets('四個角：左上白、右上純色、下緣黑；色相不被選色區改掉', (tester) async {
      await openPalette(tester, swatch: 'swatch-FF1744');
      final hue = rgbToHsv(0xFF1744).h;
      final r = tester.getRect(key('color-square'));
      await tester.tapAt(r.topRight + const Offset(-1, 1));
      await tester.pumpAndSettle();
      expect(shownHsv(tester).s, closeTo(1, 0.03));
      expect(shownHsv(tester).v, closeTo(1, 0.03));
      expect(shownHsv(tester).h, closeTo(hue, 2));
      await tester.tapAt(r.topLeft + const Offset(1, 1));
      await tester.pumpAndSettle();
      expect(shownHsv(tester).s, closeTo(0, 0.03));
      expect(shownHsv(tester).v, closeTo(1, 0.03));
      await tester.tapAt(r.bottomLeft + const Offset(1, -1));
      await tester.pumpAndSettle();
      expect(shownHsv(tester).v, closeTo(0, 0.03));
    });

    testWidgets('拖選色區：預覽即時變、還沒存；拖出框外停在邊上', (tester) async {
      await openPalette(tester, swatch: 'swatch-FF1744');
      final saves = store.saved.length;
      final r = tester.getRect(key('color-square'));
      final g = await tester.startGesture(r.center);
      await g.moveBy(const Offset(20, 0));
      await tester.pump();
      await g.moveBy(const Offset(0, 30));
      await tester.pump();
      expect(shownColor(tester), isNot(0xFF1744));
      expect(look(tester).color, 0xFFFFFF);
      expect(store.saved.length, saves);
      await g.moveTo(r.bottomRight + const Offset(500, 500));
      await tester.pump();
      expect(shownColor(tester), 0x000000);
      await g.up();
      await tester.pumpAndSettle();
      expect(store.saved.length, saves, reason: '放開也不存，要按面板的 ✓');
    });

    testWidgets('拖到黑色再拖回來：色相不丟', (tester) async {
      await openPalette(tester, swatch: 'swatch-FF1744');
      final hue = rgbToHsv(0xFF1744).h;
      final r = tester.getRect(key('color-square'));
      await tester.tapAt(r.bottomRight + const Offset(-1, -1));
      await tester.pumpAndSettle();
      expect(shownHsv(tester).v, closeTo(0, 0.03));
      await tester.tapAt(r.topRight + const Offset(-1, 1));
      await tester.pumpAndSettle();
      expect(shownHsv(tester).h, closeTo(hue, 2));
      expect(shownHsv(tester).v, closeTo(1, 0.03));
    });

    testWidgets('色條：換色相，飽和度、亮度不變；兩端都是紅；拖出去停在兩端', (tester) async {
      await openPalette(tester, swatch: 'swatch-FF1744');
      final before = rgbToHsv(0xFF1744);
      final bar = tester.getRect(key('hue-bar'));
      await tester.tapAt(Offset(bar.left + bar.width / 2, bar.center.dy));
      await tester.pumpAndSettle();
      expect(shownHsv(tester).h, closeTo(180, 3));
      expect(shownHsv(tester).s, closeTo(before.s, 0.02));
      expect(shownHsv(tester).v, closeTo(before.v, 0.02));
      final g = await tester.startGesture(bar.center);
      await g.moveBy(const Offset(10, 0));
      await tester.pump();
      await g.moveTo(Offset(bar.right + 400, bar.center.dy));
      await tester.pump();
      expect(
        rgbToHsv(shownColor(tester)).h,
        anyOf(closeTo(0, 1), closeTo(360, 1)),
      );
      expect(tester.getCenter(key('hue-thumb')).dx, closeTo(bar.right, 1.5));
      await g.moveTo(Offset(bar.left - 400, bar.center.dy));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(tester.getCenter(key('hue-thumb')).dx, closeTo(bar.left, 1.5));
    });

    testWidgets('白色（沒有色相）時拉色條，再拉選色區：用色條選的色相', (tester) async {
      await openPalette(tester); // 預設白色
      final bar = tester.getRect(key('hue-bar'));
      await tester.tapAt(Offset(bar.left + bar.width / 2, bar.center.dy));
      await tester.pumpAndSettle();
      expect(shownColor(tester), 0xFFFFFF, reason: '白色換色相還是白色');
      final r = tester.getRect(key('color-square'));
      await tester.tapAt(r.topRight + const Offset(-1, 1));
      await tester.pumpAndSettle();
      expect(shownHsv(tester).h, closeTo(180, 3));
    });

    testWidgets('調色盤的 ✕：回到進來前的顏色，回到顏色頁（面板還在）', (tester) async {
      await openPalette(tester, swatch: 'swatch-FF1744');
      final r = tester.getRect(key('color-square'));
      await tester.tapAt(r.center);
      await tester.pumpAndSettle();
      expect(shownColor(tester), isNot(0xFF1744));
      await press(tester, 'palette-cancel');
      expect(shownColor(tester), 0xFF1744);
      expect(key('palette-open'), findsOneWidget);
      expect(key('text-style-panel'), findsOneWidget);
    });

    testWidgets('調色盤的 ✓：回到顏色頁，顏色留在草稿；面板的 ✓ 才存', (tester) async {
      await openPalette(tester);
      final r = tester.getRect(key('color-square'));
      await tester.tapAt(r.topRight + const Offset(-1, 1));
      await tester.pumpAndSettle();
      final picked = shownColor(tester);
      await press(tester, 'palette-confirm');
      expect(key('palette-open'), findsOneWidget);
      expect(shownColor(tester), picked);
      expect(look(tester).color, 0xFFFFFF);
      await press(tester, 'style-confirm');
      expect(look(tester).color, picked);
    });

    testWidgets('直著拖選色區：面板不會跟著動', (tester) async {
      await openPalette(tester);
      final before = tester.getTopLeft(key('color-square'));
      final r = tester.getRect(key('color-square'));
      final g = await tester.startGesture(r.center);
      await g.moveBy(const Offset(0, 20));
      await tester.pump();
      await g.moveBy(const Offset(0, 20));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(key('color-square')), before);
    });
  });

  group('顏色頁：陰影', () {
    Future<void> openShadow(WidgetTester tester) async {
      await openStyle(tester);
      await press(tester, 'color-sub-shadow');
    }

    testWidgets('⊘ 關掉陰影：預覽馬上變、還沒存；再按一次開回來', (tester) async {
      await openShadow(tester);
      final saves = store.saved.length;
      await press(tester, 'shadow-off');
      expect(overlayLooks(tester).single.shadow, isFalse);
      expect(look(tester).shadow, isTrue);
      expect(store.saved.length, saves);
      await press(tester, 'shadow-off');
      expect(overlayLooks(tester).single.shadow, isTrue);
    });

    testWidgets('X、Y、透明度三條滑桿：預覽馬上變，位移存成左右、上下', (tester) async {
      await openShadow(tester);
      final before = look(tester);
      await tester.drag(key('shadow-x'), const Offset(150, 0));
      await tester.pumpAndSettle();
      await tester.drag(key('shadow-y'), const Offset(-150, 0));
      await tester.pumpAndSettle();
      await tester.drag(key('shadow-opacity'), const Offset(-150, 0));
      await tester.pumpAndSettle();
      final d = overlayLooks(tester).single;
      expect(d.shadowX, greaterThan(before.shadowX));
      expect(d.shadowY, lessThan(before.shadowY));
      expect(d.shadowOpacity, lessThan(before.shadowOpacity));
      await press(tester, 'style-confirm');
      expect(look(tester).shadowX, d.shadowX);
      expect(look(tester).shadowY, d.shadowY);
    });

    testWidgets('X、Y 拉到兩端停在 -30、30；透明度 0、100', (tester) async {
      await openShadow(tester);
      await tester.drag(key('shadow-x'), const Offset(3000, 0));
      await tester.drag(key('shadow-y'), const Offset(-3000, 0));
      await tester.pumpAndSettle();
      expect(overlayLooks(tester).single.shadowX, 30);
      expect(overlayLooks(tester).single.shadowY, -30);
      await tester.drag(key('shadow-opacity'), const Offset(-3000, 0));
      await tester.pumpAndSettle();
      expect(overlayLooks(tester).single.shadowOpacity, 0);
      await tester.drag(key('shadow-opacity'), const Offset(3000, 0));
      await tester.pumpAndSettle();
      expect(overlayLooks(tester).single.shadowOpacity, 100);
    });

    testWidgets('陰影關著時拉滑桿：自動打開', (tester) async {
      await openShadow(tester);
      await press(tester, 'shadow-off');
      expect(overlayLooks(tester).single.shadow, isFalse);
      await tester.drag(key('shadow-x'), const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(overlayLooks(tester).single.shadow, isTrue);
    });

    testWidgets('手改過的存檔陰影超出範圍：面板照樣打開，滑桿停在邊上', (tester) async {
      final bad = one.texts.first.copyWith(
        look: const TextLook(shadowX: 99, shadowY: -99, shadowOpacity: 500),
      );
      await openEditor(tester, texts: [bad]);
      await lineAt(tester, 100);
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      await press(tester, 'text-style');
      await press(tester, 'color-sub-shadow');
      expect(tester.takeException(), isNull);
      expect(tester.widget<Slider>(key('shadow-x')).value, 30);
      expect(tester.widget<Slider>(key('shadow-y')).value, -30);
      expect(tester.widget<Slider>(key('shadow-opacity')).value, 100);
    });

    testWidgets('顏色頁的兩個小分頁來回切，草稿不丟', (tester) async {
      await openStyle(tester);
      await press(tester, 'swatch-FF1744');
      await press(tester, 'color-sub-shadow');
      await press(tester, 'color-sub-text');
      expect(shownColor(tester), 0xFF1744);
      expect(
        find.descendant(
          of: key('swatch-FF1744'),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );
    });
  });

  group('排版頁：大小、框寬、對齊', () {
    Future<void> openLayout(WidgetTester tester) async {
      await openStyle(tester);
      await press(tester, 'style-tab-layout');
    }

    testWidgets('對齊鈕：按一下換下一種，置左→置中→置右→置左', (tester) async {
      await openLayout(tester);
      expect(overlayLooks(tester).single.align, TextAlignment.center);
      final seen = <TextAlignment>[];
      for (var i = 0; i < 4; i++) {
        await press(tester, 'align-button');
        seen.add(overlayLooks(tester).single.align);
      }
      expect(seen, [
        TextAlignment.right,
        TextAlignment.left,
        TextAlignment.center,
        TextAlignment.right,
      ]);
      expect(look(tester).align, TextAlignment.center, reason: '還沒按 ✓');
    });

    testWidgets('大小滑桿：預覽馬上變，拉到最左停在 8、最右停在 300，旁邊顯示數字', (tester) async {
      await openLayout(tester);
      await tester.drag(key('size-slider'), const Offset(3000, 0));
      await tester.pumpAndSettle();
      expect(overlayLooks(tester).single.size, 300);
      expect(
        find.descendant(of: key('size-value'), matching: find.text('300')),
        findsOneWidget,
      );
      await tester.drag(key('size-slider'), const Offset(-3000, 0));
      await tester.pumpAndSettle();
      expect(overlayLooks(tester).single.size, 8);
      expect(look(tester).size, 56, reason: '還沒按 ✓');
    });

    testWidgets('框寬滑桿：0.1～1', (tester) async {
      await openLayout(tester);
      await tester.drag(key('width-slider'), const Offset(-3000, 0));
      await tester.pumpAndSettle();
      expect(overlayLooks(tester).single.width, closeTo(0.1, 0.001));
      await tester.drag(key('width-slider'), const Offset(3000, 0));
      await tester.pumpAndSettle();
      expect(overlayLooks(tester).single.width, 1);
    });

    testWidgets('編輯中拉角落把手：滑桿和數字跟著（兩邊同步）', (tester) async {
      await openLayout(tester);
      await dragBy(
        tester,
        tester.getCenter(key('text-handle-corner')),
        const Offset(60, 40),
      );
      final size = overlayLooks(tester).single.size;
      expect(size, isNot(56));
      expect(tester.widget<Slider>(key('size-slider')).value, size.toDouble());
      expect(
        find.descendant(of: key('size-value'), matching: find.text('$size')),
        findsOneWidget,
      );
    });

    testWidgets('小螢幕（360×640）每一頁都不溢出', (tester) async {
      await openEditor(tester, texts: one.texts, screen: const Size(360, 640));
      await lineAt(tester, 100);
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      await press(tester, 'text-style');
      expect(tester.takeException(), isNull, reason: '顏色／文本');
      await press(tester, 'color-sub-shadow');
      expect(tester.takeException(), isNull, reason: '顏色／陰影');
      await press(tester, 'color-sub-text');
      await press(tester, 'palette-open');
      expect(tester.takeException(), isNull, reason: '調色盤');
      await press(tester, 'palette-cancel');
      await press(tester, 'style-tab-layout');
      expect(tester.takeException(), isNull, reason: '排版');
    });
  });

  group('框上的紅色 ✕（刪除）', () {
    testWidgets('選取後出現；點了刪掉，可以復原一步', (tester) async {
      await openSelected(tester);
      expect(key('text-delete-badge'), findsOneWidget);
      await press(tester, 'text-delete-badge');
      expect(timelineState(tester).texts, isEmpty);
      expect(textState(tester).selected, isNull);
      await press(tester, 'undo');
      expect(timelineState(tester).texts, hasLength(1));
      expect(timelineState(tester).canUndo, isFalse, reason: '只有一步');
    });

    testWidgets('沒選取、紅線離開文字時間：不出現', (tester) async {
      await openEditor(tester, texts: one.texts);
      await lineAt(tester, 100);
      expect(key('text-delete-badge'), findsNothing);
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      expect(key('text-delete-badge'), findsOneWidget);
      await lineAt(tester, 500);
      expect(key('text-delete-badge'), findsNothing);
    });

    testWidgets('文字在畫面角落時，紅色 ✕ 還點得到（不被裁掉）', (tester) async {
      final corner = one.texts.first.copyWith(
        look: const TextLook(x: 0, y: 0, width: 0.2),
      );
      await openEditor(tester, texts: [corner]);
      await lineAt(tester, 100);
      await tester.tapAt(centerOf(tester, const TextLook(x: 0, y: 0)));
      await tester.pumpAndSettle();
      final badge = tester.getCenter(key('text-delete-badge'));
      expect(canvasRect(tester).contains(badge), isTrue);
      await tester.tapAt(badge);
      await tester.pumpAndSettle();
      expect(timelineState(tester).texts, isEmpty);
    });

    testWidgets('樣式編輯中按：面板收起，復原回到原本的樣式', (tester) async {
      await openStyle(tester);
      await press(tester, 'swatch-FF1744');
      await press(tester, 'text-delete-badge');
      expect(key('text-style-panel'), findsNothing);
      expect(timelineState(tester).texts, isEmpty);
      await press(tester, 'undo');
      expect(look(tester).color, 0xFFFFFF);
    });
  });
}
