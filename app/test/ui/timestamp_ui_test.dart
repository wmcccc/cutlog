// 時間戳的畫面：預覽、時間戳軌、選取、拖動、樣式面板、開關（`docs/archive/04-text.md` 小項 5）。
import 'dart:async';

import 'package:app/logic/capture_time.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/text_template.dart';
import 'package:app/logic/timestamp.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_trim.dart';
import 'text_ui_helpers.dart';

// 甲 0～300（300 格）、乙 300～840（540 格）
CaptureAt at(int h, int m) => CaptureAt(DateTime.utc(2026, 12, 20, h, m));
const labelA = '2026.12.20 09:41';
const labelB = '2026.12.20 10:15';

Finder key(String k) => find.byKey(ValueKey(k));

FakeCaptureReader times({bool error = false}) => FakeCaptureReader()
  ..results['/data/a.mp4'] = error
      ? const CaptureError('權限沒了\n完整錯誤第二行')
      : at(9, 41)
  ..results['/data/b.mp4'] = at(10, 15);

Future<void> open(
  WidgetTester tester, {
  FakeCaptureReader? reader,
  List<Clip> clips = const [clipA, clipB],
  List<TextItem> texts = const [],
  TimestampSettings stamp = const TimestampSettings(),
}) async {
  await openEditor(
    tester,
    clips: clips,
    texts: texts,
    stamp: stamp,
    captureTimes: reader ?? times(),
  );
  await tester.pumpAndSettle();
}

TimestampSettings stampNow(WidgetTester tester) =>
    timelineState(tester).timestamp;

/// 預覽上時間戳畫了什麼（最後一個項目，而且是時間戳的字）。
List<String> shown(WidgetTester tester) => overlayTexts(tester);

/// 畫面中間、字小一點的樣式：測試沒載入真字型（每個字一個全形寬），
/// 預設的框會被撐成兩行而超出畫面；真字型的行數在 text_render_test 驗。
const mid = TextLook(x: 0.5, y: 0.5, size: 20, width: 0.6);

/// 開剪輯頁、紅線在甲裡、點一下選取時間戳（用 [mid] 樣式）。
Future<void> openMid(WidgetTester tester) async {
  await open(tester, stamp: const TimestampSettings(look: mid));
  await lineAt(tester, 100);
  await tester.tapAt(centerOf(tester, mid));
  await tester.pumpAndSettle();
}

Future<void> selectStampOnCanvas(WidgetTester tester) async {
  await tester.tapAt(centerOf(tester, defaultTimestampLook));
  await tester.pumpAndSettle();
}

void main() {
  group('預覽', () {
    testWidgets('每段顯示自己的時間：紅線進乙就換成乙的', (tester) async {
      await open(tester);
      await lineAt(tester, 100);
      expect(shown(tester), [labelA]);
      await lineAt(tester, 299);
      expect(shown(tester), [labelA]);
      await lineAt(tester, 300);
      expect(shown(tester), [labelB]);
      await lineAt(tester, 839);
      expect(shown(tester), [labelB]);
    });

    testWidgets('用時間戳設定的樣式畫', (tester) async {
      await open(
        tester,
        stamp: TimestampSettings(
          look: defaultTimestampLook.copyWith(color: 0xFF0000),
        ),
      );
      await lineAt(tester, 100);
      expect(overlayLooks(tester).single.color, 0xFF0000);
    });

    testWidgets('蓋在所有文字上面：時間戳是最後畫的', (tester) async {
      final text = TextItem(text: '甲', clip: 0, from: 0, to: 18000);
      await open(tester, texts: [text]);
      await lineAt(tester, 100);
      expect(shown(tester), ['甲', labelA]);
    });

    testWidgets('關掉：預覽沒有時間戳', (tester) async {
      await open(tester, stamp: const TimestampSettings(enabled: false));
      await lineAt(tester, 100);
      expect(shown(tester), isEmpty);
    });

    testWidgets('沒有時間的檔案（本來沒記）：不畫，也沒有時間戳軌', (tester) async {
      await open(tester, reader: FakeCaptureReader());
      await lineAt(tester, 100);
      expect(shown(tester), isEmpty);
      expect(key('stamp-track'), findsNothing);
    });

    testWidgets('讀取出錯的段：預覽不畫', (tester) async {
      await open(tester, reader: times(error: true));
      await lineAt(tester, 100);
      expect(shown(tester), isEmpty);
      await lineAt(tester, 400);
      expect(shown(tester), [labelB]);
    });

    testWidgets('黑畫面沒有時間戳', (tester) async {
      await open(tester, clips: [clipA, Clip.black(frames: 120), clipB]);
      await lineAt(tester, 350);
      expect(shown(tester), isEmpty);
      await lineAt(tester, 450);
      expect(shown(tester), [labelB]);
    });

    testWidgets('讀完才出現：還在讀時先不畫', (tester) async {
      final reader = times()..gate = Completer<void>();
      await openEditor(tester, captureTimes: reader);
      await tester.pump();
      await lineAt(tester, 100);
      expect(shown(tester), isEmpty);
      reader.gate!.complete();
      await tester.pumpAndSettle();
      expect(shown(tester), [labelA]);
    });
  });

  group('時間戳軌', () {
    testWidgets('在片段下面、文字軌上面；每段一條，寫著時間', (tester) async {
      final text = TextItem(text: '甲', clip: 0, from: 0, to: 18000);
      await open(tester, texts: [text]);
      final strip = tester.getRect(key('clip-strip'));
      final track = tester.getRect(key('stamp-track'));
      final textTrack = tester.getRect(key('text-track'));
      expect(track.top, greaterThanOrEqualTo(strip.bottom));
      expect(textTrack.top, greaterThanOrEqualTo(track.bottom));
      expect(
        find.descendant(of: key('stamp-bar-0'), matching: find.text(labelA)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: key('stamp-bar-1'), matching: find.text(labelB)),
        findsOneWidget,
      );
    });

    testWidgets('長度和位置：1 格 1 點，甲 300 寬、乙接在後面', (tester) async {
      await open(tester);
      expect(tester.getSize(key('stamp-bar-0')).width, 300);
      expect(
        tester.getTopLeft(key('stamp-bar-1')).dx -
            tester.getTopLeft(key('stamp-bar-0')).dx,
        300,
      );
    });

    testWidgets('跟著紅線走', (tester) async {
      await open(tester);
      final before = tester.getTopLeft(key('stamp-bar-0')).dx;
      await lineAt(tester, 100);
      expect(
        tester.getTopLeft(key('stamp-bar-0')).dx,
        closeTo(before - 100, 1),
      );
    });

    testWidgets('關掉：整條軌不見；打開又出現', (tester) async {
      await open(tester);
      expect(key('stamp-track'), findsOneWidget);
      await press(tester, 'timestamp-toggle');
      expect(key('stamp-track'), findsNothing);
      await press(tester, 'timestamp-toggle');
      expect(key('stamp-track'), findsOneWidget);
    });

    testWidgets('點一條：選取時間戳；紅線不在那段就跳到開頭', (tester) async {
      await open(tester);
      await lineAt(tester, 100);
      // 乙的條一半在畫面外，點看得到的那一段
      await tester.tapAt(
        tester.getTopLeft(key('stamp-bar-1')) + const Offset(50, 14),
      );
      await tester.pumpAndSettle();
      expect(textState(tester).stamp, isTrue);
      expect(playhead(tester), 300);
      expect(key('stamp-bar-selected-1'), findsOneWidget);
    });

    testWidgets('點一條：紅線已經在那段裡就不動', (tester) async {
      await open(tester);
      await lineAt(tester, 100);
      await tester.tap(key('stamp-bar-0'));
      await tester.pumpAndSettle();
      expect(textState(tester).stamp, isTrue);
      expect(playhead(tester), 100);
    });

    testWidgets('出錯的段：顯示「!」，點了看到完整錯誤，不選取', (tester) async {
      await open(tester, reader: times(error: true));
      expect(
        find.descendant(of: key('stamp-bar-0'), matching: find.text('!')),
        findsOneWidget,
      );
      expect(find.textContaining('完整錯誤第二行'), findsNothing);
      await tester.tap(key('stamp-bar-0'));
      await tester.pumpAndSettle();
      expect(find.textContaining('完整錯誤第二行'), findsOneWidget);
      expect(find.textContaining('a.mp4'), findsWidgets);
      expect(textState(tester).stamp, isFalse);
    });

    testWidgets('樣式面板開著：軌被面板蓋住', (tester) async {
      await open(tester);
      await lineAt(tester, 100);
      await selectStampOnCanvas(tester);
      await press(tester, 'stamp-style');
      expect(key('text-style-panel'), findsOneWidget);
      expect(key('stamp-track'), findsNothing);
    });
  });

  group('點預覽上的時間戳', () {
    testWidgets('選取：出現框、紅色 ✕、把手；按鈕列換成時間戳的', (tester) async {
      await open(tester);
      await lineAt(tester, 100);
      await selectStampOnCanvas(tester);
      expect(textState(tester).stamp, isTrue);
      expect(key('stamp-selection-box'), findsOneWidget);
      expect(key('text-delete-badge'), findsOneWidget);
      expect(key('text-handle-corner'), findsOneWidget);
      expect(key('stamp-style'), findsOneWidget);
      expect(key('stamp-reset'), findsOneWidget);
      expect(key('stamp-off'), findsOneWidget);
      expect(key('text-edit'), findsNothing, reason: '時間戳不能改字');
    });

    testWidgets('點空白處：取消選取', (tester) async {
      await open(tester);
      await lineAt(tester, 100);
      await selectStampOnCanvas(tester);
      await tester.tapAt(canvasRect(tester).topLeft + const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(textState(tester).stamp, isFalse);
    });

    testWidgets('拖動：存成畫面寬高的比例，一次拖動一步復原', (tester) async {
      await open(tester);
      await lineAt(tester, 100);
      await selectStampOnCanvas(tester);
      final c = canvasRect(tester);
      await dragBy(
        tester,
        centerOf(tester, defaultTimestampLook),
        const Offset(-60, -40),
      );
      final look = stampNow(tester).look;
      expect(look.x, closeTo(defaultTimestampLook.x - 60 / c.width, 0.005));
      expect(look.y, closeTo(defaultTimestampLook.y - 40 / c.height, 0.005));
      await press(tester, 'undo');
      expect(stampNow(tester).look, defaultTimestampLook);
      expect(timelineState(tester).canUndo, isFalse);
    });

    testWidgets('拖到畫面外：位置停在 -1～2', (tester) async {
      await open(tester);
      await lineAt(tester, 100);
      await selectStampOnCanvas(tester);
      await dragBy(
        tester,
        centerOf(tester, defaultTimestampLook),
        const Offset(5000, 5000),
      );
      expect(stampNow(tester).look.x, maxTextPosition);
      expect(stampNow(tester).look.y, maxTextPosition);
    });

    testWidgets('角落把手：往外拉變大', (tester) async {
      await openMid(tester);
      await dragBy(
        tester,
        tester.getCenter(key('text-handle-corner')),
        const Offset(40, 20),
      );
      expect(stampNow(tester).look.size, greaterThan(mid.size));
    });

    testWidgets('左右把手：改框寬', (tester) async {
      await openMid(tester);
      await dragBy(
        tester,
        tester.getCenter(key('text-handle-right')),
        const Offset(-30, 0),
      );
      expect(stampNow(tester).look.width, lessThan(mid.width));
    });

    testWidgets('紅色 ✕：關掉時間戳（不是刪掉），可復原', (tester) async {
      await open(tester);
      await lineAt(tester, 100);
      await selectStampOnCanvas(tester);
      await press(tester, 'text-delete-badge');
      expect(stampNow(tester).enabled, isFalse);
      expect(textState(tester).stamp, isFalse);
      expect(shown(tester), isEmpty);
      await press(tester, 'undo');
      expect(stampNow(tester).enabled, isTrue);
      expect(shown(tester), [labelA]);
    });

    testWidgets('「回到預設位置」：位置回預設，大小不變', (tester) async {
      await open(
        tester,
        stamp: TimestampSettings(
          look: defaultTimestampLook.copyWith(x: 0.2, y: 0.2, size: 90),
        ),
      );
      await lineAt(tester, 100);
      await tester.tapAt(
        centerOf(tester, defaultTimestampLook.copyWith(x: 0.2, y: 0.2)),
      );
      await tester.pumpAndSettle();
      await press(tester, 'stamp-reset');
      expect(stampNow(tester).look.x, defaultTimestampLook.x);
      expect(stampNow(tester).look.size, 90);
    });

    testWidgets('「關閉時間戳」鈕：同紅色 ✕', (tester) async {
      await open(tester);
      await lineAt(tester, 100);
      await selectStampOnCanvas(tester);
      await press(tester, 'stamp-off');
      expect(stampNow(tester).enabled, isFalse);
    });

    testWidgets('選了時間戳再點某句文字：換選那句，時間戳取消', (tester) async {
      final text = TextItem(
        text: '甲',
        clip: 0,
        from: 0,
        to: 18000,
        look: const TextLook(y: 0.2),
      );
      await open(tester, texts: [text]);
      await lineAt(tester, 100);
      await selectStampOnCanvas(tester);
      await tester.tapAt(centerOf(tester, const TextLook(y: 0.2)));
      await tester.pumpAndSettle();
      expect(textState(tester).stamp, isFalse);
      expect(textState(tester).selected, 0);
    });
  });

  group('樣式面板', () {
    Future<void> openPanel(WidgetTester tester) async {
      await open(tester);
      await lineAt(tester, 100);
      await selectStampOnCanvas(tester);
      await press(tester, 'stamp-style');
    }

    testWidgets('沒有「改字」鈕，顏色、排版、模板分頁都在', (tester) async {
      await openPanel(tester);
      expect(key('text-style-panel'), findsOneWidget);
      expect(key('style-keyboard'), findsNothing);
      expect(key('style-tab-color'), findsOneWidget);
      expect(key('style-tab-layout'), findsOneWidget);
      expect(key('style-tab-template'), findsOneWidget);
    });

    testWidgets('改顏色：預覽馬上變，✓ 才存、可復原；✕ 還原', (tester) async {
      await openPanel(tester);
      await press(tester, 'swatch-FF1744');
      expect(overlayLooks(tester).single.color, 0xFF1744);
      expect(stampNow(tester).look.color, 0xFFFFFF);
      await press(tester, 'style-cancel');
      expect(overlayLooks(tester).single.color, 0xFFFFFF);
      expect(key('text-style-panel'), findsNothing);

      await press(tester, 'stamp-style');
      await press(tester, 'swatch-FF1744');
      final saves = store.saved.length;
      await press(tester, 'style-confirm');
      expect(store.saved.length, saves + 1);
      expect(stampNow(tester).look.color, 0xFF1744);
      expect(store.storedTimestamp.look.color, 0xFF1744);
      await press(tester, 'undo');
      expect(stampNow(tester).look.color, 0xFFFFFF);
    });

    testWidgets('面板開著：其他剪輯按鈕停用，時間戳開關也停用', (tester) async {
      await openPanel(tester);
      expect(enabled(tester, 'timestamp-toggle'), isFalse);
      expect(enabled(tester, 'text-add'), isFalse);
    });

    testWidgets('樣式面板：大小滑桿改了預覽馬上變', (tester) async {
      await openPanel(tester);
      await press(tester, 'style-tab-layout');
      await tester.drag(key('size-slider'), const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(
        overlayLooks(tester).single.size,
        isNot(defaultTimestampLook.size),
      );
    });

    testWidgets('模板分頁：套用文字的模板＝複製樣式；✓ 後目前模板不變', (tester) async {
      const bottom = TextLook(y: 0.9, size: 40, color: 0xFFD400);
      await openEditor(
        tester,
        templates: FakeTemplateStore()
          ..stored = const TemplateData(
            templates: [TextTemplate('模板1', bottom)],
          ),
        captureTimes: times(),
      );
      await tester.pumpAndSettle();
      await lineAt(tester, 100);
      await selectStampOnCanvas(tester);
      await press(tester, 'stamp-style');
      await press(tester, 'style-tab-template');
      await press(tester, 'template-模板1');
      expect(overlayLooks(tester).single, bottom);
      await press(tester, 'style-confirm');
      expect(stampNow(tester).look, bottom);
      expect(templateStore.stored.current, isNull);
      expect(templateStore.saves, 0);
    });

    testWidgets('模板分頁：「預設樣式」套的是時間戳的預設，不是文字的', (tester) async {
      await open(
        tester,
        stamp: TimestampSettings(
          look: defaultTimestampLook.copyWith(color: 0xFF0000),
        ),
      );
      await lineAt(tester, 100);
      await tester.tapAt(
        centerOf(tester, defaultTimestampLook.copyWith(color: 0xFF0000)),
      );
      await tester.pumpAndSettle();
      await press(tester, 'stamp-style');
      await press(tester, 'style-tab-template');
      await press(tester, 'template-default');
      expect(overlayLooks(tester).single, defaultTimestampLook);
    });

    testWidgets('模板分頁：存成模板存的是時間戳現在的樣子', (tester) async {
      await openPanel(tester);
      await press(tester, 'swatch-FF1744');
      await press(tester, 'style-tab-template');
      await press(tester, 'template-save');
      expect(templateStore.stored.templates.single.name, '模板1');
      expect(templateStore.stored.templates.single.look.color, 0xFF1744);
      expect(
        templateStore.stored.templates.single.look.align,
        TextAlignment.right,
      );
    });

    testWidgets('點預覽空白處：照 ✓ 存起來', (tester) async {
      await openPanel(tester);
      await press(tester, 'swatch-FF1744');
      await tester.tapAt(canvasRect(tester).topLeft + const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(stampNow(tester).look.color, 0xFF1744);
      expect(key('text-style-panel'), findsNothing);
    });
  });

  group('開關按鈕', () {
    testWidgets('寫著現在的狀態；點一下關、再點一下開', (tester) async {
      await open(tester);
      expect(find.text('時間戳：開'), findsOneWidget);
      await press(tester, 'timestamp-toggle');
      expect(find.text('時間戳：關'), findsOneWidget);
      expect(stampNow(tester).enabled, isFalse);
      expect(store.storedTimestamp.enabled, isFalse);
      await press(tester, 'timestamp-toggle');
      expect(stampNow(tester).enabled, isTrue);
    });

    testWidgets('每次開關算一步，可以復原、重做', (tester) async {
      await open(tester);
      await press(tester, 'timestamp-toggle');
      await press(tester, 'undo');
      expect(stampNow(tester).enabled, isTrue);
      await press(tester, 'redo');
      expect(stampNow(tester).enabled, isFalse);
    });

    testWidgets('關掉時預覽和軌都沒有，打開恢復', (tester) async {
      await open(tester);
      await lineAt(tester, 100);
      await press(tester, 'timestamp-toggle');
      expect(shown(tester), isEmpty);
      expect(key('stamp-track'), findsNothing);
      await press(tester, 'timestamp-toggle');
      expect(shown(tester), [labelA]);
    });

    testWidgets('沒有片段：不能按', (tester) async {
      await open(tester, clips: const []);
      expect(enabled(tester, 'timestamp-toggle'), isFalse);
    });

    testWidgets('選取中按關掉：取消選取', (tester) async {
      await open(tester);
      await lineAt(tester, 100);
      await selectStampOnCanvas(tester);
      await press(tester, 'timestamp-toggle');
      expect(textState(tester).stamp, isFalse);
    });

    testWidgets('存檔失敗：顯示完整錯誤，狀態不變', (tester) async {
      await open(tester);
      store.saveError = StateError('磁碟滿了');
      await press(tester, 'timestamp-toggle');
      expect(stampNow(tester).enabled, isTrue);
      expect(find.textContaining('磁碟滿了'), findsWidgets);
    });
  });
}
