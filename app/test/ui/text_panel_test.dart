// 文字的按鈕列、打字視窗、樣式面板（`specs/04-text.md` 小項 2）。
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/ui/sequence_controller.dart';
import 'package:app/ui/text_edit_controller.dart';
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

TextLook look(WidgetTester tester) => timelineState(tester).texts.single.look;

Future<void> typeAndDone(WidgetTester tester, String text) async {
  await tester.enterText(key('text-edit-field'), text);
  await tester.pump();
  await tester.tap(key('text-edit-done'));
  await tester.pumpAndSettle();
}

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

  group('樣式面板', () {
    testWidgets('按「樣式」：面板蓋住時間軸，預覽還在；收起回到時間軸', (tester) async {
      await openSelected(tester);
      await press(tester, 'text-style');
      expect(key('text-style-panel'), findsOneWidget);
      expect(key('clip-strip'), findsNothing);
      expect(key('text-track'), findsNothing);
      expect(key('sequence-canvas'), findsOneWidget);
      await press(tester, 'text-style-close');
      expect(key('text-style-panel'), findsNothing);
      expect(key('clip-strip'), findsOneWidget);
      expect(textState(tester).selected, 0, reason: '收起面板不取消選取');
    });

    testWidgets('點預覽上的空白處：取消選取、面板跟著收起', (tester) async {
      await openSelected(tester);
      await press(tester, 'text-style');
      await tester.tapAt(canvasRect(tester).topLeft + const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(key('text-style-panel'), findsNothing);
      expect(textState(tester).selected, isNull);
    });

    group('顏色', () {
      testWidgets('點色塊：預覽馬上變、存檔有寫、可以復原', (tester) async {
        await openSelected(tester);
        await press(tester, 'text-style');
        await press(tester, 'swatch-FF3B30');
        expect(overlayLooks(tester).single.color, 0xFF3B30);
        expect(look(tester).color, 0xFF3B30);
        expect(store.storedTexts.single.look.color, 0xFF3B30);
        await press(tester, 'undo');
        expect(look(tester).color, 0xFFFFFF);
      });

      testWidgets('調色盤：拖動中預覽馬上變、不存；放開存一步', (tester) async {
        await openSelected(tester);
        await press(tester, 'text-style');
        // 白色的飽和度是 0，轉色相看不出變化：先換成有顏色的
        await press(tester, 'swatch-FF3B30');
        final saves = store.saved.length;
        final gesture = await tester.startGesture(
          tester.getCenter(key('color-hue')),
        );
        await gesture.moveBy(const Offset(20, 0));
        await tester.pump();
        await gesture.moveBy(const Offset(40, 0));
        await tester.pump();
        expect(overlayLooks(tester).single.color, isNot(0xFF3B30));
        expect(look(tester).color, 0xFF3B30, reason: '放開前時間軸裡還是舊的');
        expect(store.saved.length, saves);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(store.saved.length, saves + 1);
      });

      testWidgets('調色盤：飽和度、亮度也能拖', (tester) async {
        await openSelected(tester);
        await press(tester, 'text-style');
        await tester.drag(key('color-val'), const Offset(-100, 0));
        await tester.pumpAndSettle();
        expect(look(tester).color, isNot(0xFFFFFF));
      });

      testWidgets('收藏目前的顏色、之後點它套用；存在資料庫', (tester) async {
        await openSelected(tester);
        await press(tester, 'text-style');
        await press(tester, 'swatch-FFD400');
        await press(tester, 'fav-add');
        expect(store.storedFavorites, [0xFFD400]);
        await press(tester, 'swatch-FFFFFF');
        expect(look(tester).color, 0xFFFFFF);
        await press(tester, 'fav-FFD400');
        expect(look(tester).color, 0xFFD400);
      });

      testWidgets('長按常用色：刪掉', (tester) async {
        await openSelected(tester);
        store.storedFavorites = [0xABCDEF];
        await containerOf(tester)
            .read(textEditControllerProvider.notifier)
            .loadFavorites();
        await press(tester, 'text-style');
        await tester.longPress(key('fav-ABCDEF'));
        await tester.pumpAndSettle();
        expect(store.storedFavorites, isEmpty);
        expect(key('fav-ABCDEF'), findsNothing);
      });

      testWidgets('常用色存檔壞掉：畫面上顯示完整錯誤', (tester) async {
        await openSelected(tester);
        store.favoriteError = const FormatException('常用色壞了');
        await containerOf(tester)
            .read(textEditControllerProvider.notifier)
            .loadFavorites();
        await press(tester, 'text-style');
        expect(find.textContaining('常用色壞了'), findsOneWidget);
      });
    });

    group('陰影', () {
      testWidgets('開關：預覽馬上變、存檔有寫', (tester) async {
        await openSelected(tester);
        await press(tester, 'text-style');
        await press(tester, 'tab-shadow');
        await tester.tap(key('shadow-switch'));
        await tester.pumpAndSettle();
        expect(overlayLooks(tester).single.shadow, isFalse);
        expect(look(tester).shadow, isFalse);
        expect(store.storedTexts.single.look.shadow, isFalse);
      });

      testWidgets('方向、距離、透明度三條滑桿：預覽馬上變，位移存成左右上下', (tester) async {
        await openSelected(tester);
        await press(tester, 'text-style');
        await press(tester, 'tab-shadow');
        final before = look(tester);
        await tester.drag(key('shadow-distance'), const Offset(200, 0));
        await tester.pumpAndSettle();
        expect(
          look(tester).shadowX.abs() + look(tester).shadowY.abs(),
          greaterThan(before.shadowX.abs() + before.shadowY.abs()),
        );
        await tester.drag(key('shadow-angle'), const Offset(80, 0));
        await tester.pumpAndSettle();
        expect(look(tester).shadowX, isNot(before.shadowX));
        await tester.drag(key('shadow-opacity'), const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(look(tester).shadowOpacity, lessThan(before.shadowOpacity));
      });

      testWidgets('改完可以復原（一次滑動一步）', (tester) async {
        await openSelected(tester);
        await press(tester, 'text-style');
        await press(tester, 'tab-shadow');
        final before = look(tester);
        await tester.drag(key('shadow-opacity'), const Offset(-120, 0));
        await tester.pumpAndSettle();
        await press(tester, 'text-style-close');
        await press(tester, 'undo');
        expect(look(tester), before);
      });
    });

    group('對齊、大小、框寬', () {
      testWidgets('對齊：置左、置右', (tester) async {
        await openSelected(tester);
        await press(tester, 'text-style');
        await press(tester, 'tab-align');
        await press(tester, 'align-left');
        expect(look(tester).align, TextAlignment.left);
        expect(overlayLooks(tester).single.align, TextAlignment.left);
        await press(tester, 'align-right');
        expect(look(tester).align, TextAlignment.right);
      });

      testWidgets('大小滑桿：預覽馬上變，拉到最左停在 8、最右停在 300', (tester) async {
        await openSelected(tester);
        await press(tester, 'text-style');
        await press(tester, 'tab-size');
        await tester.drag(key('size-slider'), const Offset(3000, 0));
        await tester.pumpAndSettle();
        expect(look(tester).size, 300);
        await tester.drag(key('size-slider'), const Offset(-3000, 0));
        await tester.pumpAndSettle();
        expect(look(tester).size, 8);
      });

      testWidgets('框寬滑桿：0.1～1', (tester) async {
        await openSelected(tester);
        await press(tester, 'text-style');
        await press(tester, 'tab-size');
        await tester.drag(key('width-slider'), const Offset(-3000, 0));
        await tester.pumpAndSettle();
        expect(look(tester).width, closeTo(0.1, 0.001));
        await tester.drag(key('width-slider'), const Offset(3000, 0));
        await tester.pumpAndSettle();
        expect(look(tester).width, 1);
      });

      testWidgets('拉把手改大小後，滑桿的值跟著（兩邊同步）', (tester) async {
        await openSelected(tester);
        final corner = tester.getCenter(key('text-handle-corner'));
        await dragBy(tester, corner, const Offset(60, 40));
        final size = look(tester).size;
        await press(tester, 'text-style');
        await press(tester, 'tab-size');
        expect(
          tester.widget<Slider>(key('size-slider')).value,
          size.toDouble(),
        );
      });
    });

    testWidgets('存檔失敗：面板上顯示完整錯誤，文字沒變', (tester) async {
      await openSelected(tester);
      await press(tester, 'text-style');
      store.saveError = StateError('磁碟滿了');
      await press(tester, 'swatch-FF3B30');
      expect(find.textContaining('磁碟滿了'), findsWidgets);
      expect(look(tester).color, 0xFFFFFF);
    });
  });
}
