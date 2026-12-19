// 樣式面板的「字型」分頁（`docs/archive/04-text.md` 小項 6）：列出、選用、匯入、刪除、字型不能用。
import 'dart:async';
import 'dart:io';

import 'package:app/logic/text_font.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:app/logic/timestamp.dart';
import 'package:app/media/text_fonts.dart';
import 'package:app/ui/text_edit_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';
import 'fake_trim.dart';
import 'text_ui_helpers.dart';

final ttf = File('test/fixtures/fonts/t.ttf').readAsBytesSync();
final otf = File('test/fixtures/fonts/t.otf').readAsBytesSync();
final ttfId = fontIdOf(ttf);
final otfId = fontIdOf(otf);
const uriTtf = 'content://docs/ttf';
const uriOtf = 'content://docs/otf';

Finder key(String k) => find.byKey(ValueKey(k));

TimelineData timeline({String? font, int count = 1}) {
  var d = const TimelineData(clips: [clipA, clipB]);
  d = d.addText(
    60,
    text: '甲',
    look: TextLook(font: font ?? defaultTextFont),
  );
  for (var i = 1; i < count; i++) {
    d = d.addText(
      60 + 200 * i,
      text: '乙$i',
      look: TextLook(font: font ?? defaultTextFont),
    );
  }
  return d;
}

FakeFontStore withFonts({bool both = false}) => FakeFontStore()
  ..stored = [
    ImportedFont(id: ttfId, name: '手寫', uri: uriTtf, size: ttf.length),
    if (both)
      ImportedFont(id: otfId, name: '楷書', uri: uriOtf, size: otf.length),
  ];

FakeContentVideos contentWithFiles() => FakeContentVideos()
  ..fileBytes[uriTtf] = ttf
  ..fileBytes[uriOtf] = otf;

/// 開編輯頁、選第一句、開樣式面板、切到字型分頁。
Future<void> openFontTab(
  WidgetTester tester, {
  String? textFont,
  FakeFontStore? fonts,
  FakeContentVideos? content,
  TimelineData? data,
  Size screen = const Size(800, 1600),
}) async {
  final d = data ?? timeline(font: textFont);
  await openEditor(
    tester,
    texts: d.texts,
    stamp: d.timestamp,
    fonts: fonts ?? withFonts(),
    content: content ?? contentWithFiles(),
    screen: screen,
  );
  await lineAt(tester, 100);
  await tester.tapAt(centerOf(tester, const TextLook()));
  await tester.pumpAndSettle();
  await press(tester, 'text-style');
  await press(tester, 'style-tab-font');
}

TextLook saved(WidgetTester tester) => timelineState(tester).texts.first.look;

TextLook shown(WidgetTester tester) => overlayLooks(tester).first;

void main() {
  tearDown(() {
    loadedFonts.forget(ttfId);
    loadedFonts.forget(otfId);
  });

  group('列出', () {
    testWidgets('思源黑體＋匯入的字型，名字用自己的字型畫，目前的打勾', (tester) async {
      await openFontTab(tester, fonts: withFonts(both: true));
      expect(key('font-notoSansTC'), findsOneWidget);
      expect(key('font-$ttfId'), findsOneWidget);
      expect(key('font-$otfId'), findsOneWidget);
      final name = tester.widget<Text>(
        find.descendant(of: key('font-$ttfId'), matching: find.text('手寫')),
      );
      expect(name.style!.fontFamily, ttfId);
      expect(
        find.descendant(
          of: key('font-notoSansTC'),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: key('font-$ttfId'),
          matching: find.byIcon(Icons.check),
        ),
        findsNothing,
      );
    });

    testWidgets('同名的字型第二個起加 (2)', (tester) async {
      final fonts = withFonts()
        ..stored = [
          ImportedFont(id: ttfId, name: '手寫', uri: uriTtf, size: 1),
          ImportedFont(id: otfId, name: '手寫', uri: uriOtf, size: 1),
        ];
      await openFontTab(tester, fonts: fonts);
      expect(find.text('手寫'), findsOneWidget);
      expect(find.text('手寫 (2)'), findsOneWidget);
    });

    testWidgets('寫明 .ttc 只用第一個字型、字型留在原處', (tester) async {
      await openFontTab(tester);
      expect(find.textContaining('.ttc 只用'), findsOneWidget);
      expect(find.textContaining('原檔'), findsWidgets);
    });

    testWidgets('沒有匯入過：只有思源黑體和匯入鈕', (tester) async {
      await openFontTab(tester, fonts: FakeFontStore());
      expect(key('font-notoSansTC'), findsOneWidget);
      expect(key('font-import'), findsOneWidget);
    });

    testWidgets('小螢幕（360×640）不溢出', (tester) async {
      await openFontTab(
        tester,
        fonts: withFonts(both: true),
        screen: const Size(360, 640),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('選用', () {
    testWidgets('點一個字型：預覽馬上變、還沒存；✓ 才存；改字型算一步復原', (tester) async {
      await openFontTab(tester);
      await press(tester, 'font-$ttfId');
      expect(shown(tester).font, ttfId);
      expect(saved(tester).font, defaultTextFont);
      await press(tester, 'style-confirm');
      expect(saved(tester).font, ttfId);
      await press(tester, 'undo');
      expect(saved(tester).font, defaultTextFont);
    });

    testWidgets('按 ✕：變回原來的字型', (tester) async {
      await openFontTab(tester);
      await press(tester, 'font-$ttfId');
      await press(tester, 'style-cancel');
      expect(saved(tester).font, defaultTextFont);
      expect(shown(tester).font, defaultTextFont);
    });

    testWidgets('改字型，其他樣式（顏色、大小）不動', (tester) async {
      final d = const TimelineData(
        clips: [clipA, clipB],
      ).addText(60, text: '甲', look: const TextLook(color: 0x123456, size: 99));
      await openFontTab(tester, data: d);
      await press(tester, 'font-$ttfId');
      await press(tester, 'style-confirm');
      expect(saved(tester).color, 0x123456);
      expect(saved(tester).size, 99);
    });

    testWidgets('選回思源黑體', (tester) async {
      await openFontTab(tester, textFont: ttfId);
      await press(tester, 'font-notoSansTC');
      await press(tester, 'style-confirm');
      expect(saved(tester).font, defaultTextFont);
    });

    testWidgets('時間戳也有字型分頁，改了存進時間戳樣式', (tester) async {
      final d = timeline().withTimestamp(const TimestampSettings());
      await openEditor(
        tester,
        texts: d.texts,
        fonts: withFonts(),
        content: contentWithFiles(),
      );
      // 時間戳要有拍攝時間才會出現在時間軸；直接選時間戳，不靠畫面點
      final edit = containerOf(tester)
          .read(textEditControllerProvider.notifier);
      edit.selectStamp();
      edit.openPanel();
      await tester.pumpAndSettle();
      await press(tester, 'style-tab-font');
      await press(tester, 'font-$ttfId');
      await press(tester, 'style-confirm');
      expect(timelineState(tester).timestamp.look.font, ttfId);
    });
  });

  group('匯入', () {
    testWidgets('按「＋匯入字型」：清單多一個，還沒選用', (tester) async {
      final content = contentWithFiles()
        ..pickedFont = uriTtf
        ..names[uriTtf] = '手寫.ttf';
      await openFontTab(tester, fonts: FakeFontStore(), content: content);
      await press(tester, 'font-import');
      expect(key('font-$ttfId'), findsOneWidget);
      expect(find.text('手寫'), findsOneWidget);
      expect(shown(tester).font, defaultTextFont);
    });

    testWidgets('壞檔：顯示完整原因、清單不變', (tester) async {
      final content = contentWithFiles()
        ..pickedFont = uriTtf
        ..fileBytes[uriTtf] = File('test/fixtures/fonts/bad_trunc.ttf')
            .readAsBytesSync();
      await openFontTab(tester, fonts: FakeFontStore(), content: content);
      await press(tester, 'font-import');
      expect(key('font-error'), findsOneWidget);
      expect(find.textContaining('不完整'), findsWidgets);
      expect(find.byKey(ValueKey('font-$ttfId')), findsNothing);
    });

    testWidgets('已經有了：顯示提示', (tester) async {
      final content = contentWithFiles()..pickedFont = 'content://docs/copy';
      content.fileBytes['content://docs/copy'] = ttf;
      await openFontTab(tester, content: content);
      await press(tester, 'font-import');
      expect(find.textContaining('已經有了'), findsOneWidget);
    });

    testWidgets('匯入中：匯入鈕按不下去，做完恢復', (tester) async {
      final gate = Completer<void>();
      final content = contentWithFiles()
        ..pickedFont = null
        ..pickFontGate = gate;
      await openFontTab(tester, content: content);
      await tester.tap(key('font-import'));
      await tester.pump();
      expect(enabled(tester, 'font-import'), isFalse);
      gate.complete();
      await tester.pumpAndSettle();
      expect(enabled(tester, 'font-import'), isTrue);
      expect(content.pickFontCalls, 1);
    });
  });

  group('字型不能用', () {
    testWidgets('原檔讀不到：這一列標紅 !、點了看完整原因，不能選', (tester) async {
      final content = contentWithFiles()..fileBytes.remove(uriTtf);
      await openFontTab(tester, content: content);
      expect(key('font-problem-row-$ttfId'), findsOneWidget);
      await press(tester, 'font-$ttfId');
      expect(shown(tester).font, defaultTextFont, reason: '不能選');
      await press(tester, 'font-problem-row-$ttfId');
      expect(key('font-problem-text'), findsOneWidget);
      expect(find.textContaining(uriTtf), findsWidgets);
    });

    testWidgets('清單存檔壞掉：顯示完整錯誤和清空鈕', (tester) async {
      final fonts = FakeFontStore()
        ..loadError = const TimelineFormatException('第 1 個字型少了 uri');
      await openFontTab(tester, fonts: fonts);
      expect(key('font-error'), findsOneWidget);
      expect(find.textContaining('第 1 個字型少了 uri'), findsOneWidget);
      expect(key('font-import'), findsOneWidget);
      await press(tester, 'font-clear');
      await press(tester, 'confirm-ok');
      expect(key('font-error'), findsNothing);
    });
  });

  group('文字用了不能用的字型：預覽和文字軌都標紅 !', () {
    Future<void> openLost(WidgetTester tester, {FakeFontStore? fonts}) async {
      final d = timeline(font: ttfId, count: 2);
      await openEditor(
        tester,
        texts: d.texts,
        fonts: fonts ?? withFonts(),
        content: contentWithFiles()..fileBytes.remove(uriTtf),
      );
      await lineAt(tester, 100);
      await tester.pumpAndSettle();
    }

    testWidgets('預覽：那句旁邊有 !，點了看完整原因；畫的是思源黑體', (tester) async {
      await openLost(tester);
      expect(key('font-problem-0'), findsOneWidget);
      await press(tester, 'font-problem-0');
      expect(key('font-problem-text'), findsOneWidget);
      expect(find.textContaining('第 1 句文字'), findsOneWidget);
      expect(find.textContaining(uriTtf), findsWidgets);
      expect(
        loadedFonts.familyFor(ttfId),
        defaultTextFont,
        reason: '畫的時候用思源黑體',
      );
    });

    testWidgets('文字軌：每個用到的那條都有 !', (tester) async {
      await openLost(tester);
      expect(key('text-bar-font-problem-0'), findsOneWidget);
      expect(key('text-bar-font-problem-1'), findsOneWidget);
    });

    testWidgets('字型正常：沒有任何 !', (tester) async {
      final d = timeline(font: ttfId);
      await openEditor(
        tester,
        texts: d.texts,
        fonts: withFonts(),
        content: contentWithFiles(),
      );
      await lineAt(tester, 100);
      await tester.pumpAndSettle();
      expect(key('font-problem-0'), findsNothing);
      expect(key('text-bar-font-problem-0'), findsNothing);
    });

    testWidgets('字型清單裡根本沒有（存檔被手改）：也標 !', (tester) async {
      await openLost(tester, fonts: FakeFontStore());
      expect(key('font-problem-0'), findsOneWidget);
      await press(tester, 'font-problem-0');
      expect(find.textContaining('清單裡沒有'), findsOneWidget);
    });

    testWidgets('思源黑體的文字：永遠沒有 !', (tester) async {
      await openEditor(
        tester,
        texts: timeline().texts,
        fonts: FakeFontStore(),
        content: FakeContentVideos(),
      );
      await lineAt(tester, 100);
      await tester.pumpAndSettle();
      expect(key('font-problem-0'), findsNothing);
    });
  });

  group('刪除', () {
    testWidgets('確認視窗寫出用到的句數、模板數、時間戳；取消不動', (tester) async {
      final d = timeline(font: ttfId, count: 2);
      await openFontTab(
        tester,
        data: d.withTimestamp(
          TimestampSettings(look: defaultTimestampLook.copyWith(font: ttfId)),
        ),
      );
      await press(tester, 'font-delete-$ttfId');
      expect(find.textContaining('「手寫」'), findsOneWidget);
      expect(find.textContaining('2 句文字'), findsOneWidget);
      expect(find.textContaining('時間戳會改成'), findsOneWidget);
      expect(find.textContaining('不會被刪'), findsOneWidget);
      await press(tester, 'confirm-cancel');
      expect(key('font-$ttfId'), findsOneWidget);
      expect(fontStore.stored, isNotEmpty);
    });

    testWidgets('沒人用：確認視窗說沒有地方在用', (tester) async {
      await openFontTab(tester);
      await press(tester, 'font-delete-$ttfId');
      expect(find.textContaining('沒有'), findsWidgets);
      await press(tester, 'confirm-cancel');
    });

    testWidgets('確定：用到的文字變思源黑體、清單少一個、按復原拿不回來', (tester) async {
      await openFontTab(tester, textFont: ttfId);
      await press(tester, 'font-delete-$ttfId');
      await press(tester, 'confirm-ok');
      expect(key('font-$ttfId'), findsNothing);
      expect(saved(tester).font, defaultTextFont);
      expect(fontStore.stored, isEmpty);
      expect(fontContent.released, [uriTtf]);
      expect(fontContent.fileBytes[uriTtf], isNotNull, reason: '手機裡的原檔不動');
    });
  });
}
