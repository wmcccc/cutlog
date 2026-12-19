// 文字模板的畫面（`docs/archive/04-text.md` 小項 4）：存、套用、新增文字用目前模板、
// 更新／刪除要確認、復原紀錄不受影響、存檔壞掉。
import 'package:app/logic/text_item.dart';
import 'package:app/logic/text_template.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:app/ui/template_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../logic/text_helpers.dart';
import 'fake_trim.dart';
import 'text_ui_helpers.dart';

final one = put(const TimelineData(clips: [clipA, clipB]), [('甲', 60)]);

Finder key(String k) => find.byKey(ValueKey(k));

const yellow = TextLook(color: 0xFFD400, y: 0.9, size: 40);
const white = TextLook(color: 0xFFFFFF, y: 0.9, size: 40);

Future<void> openSelected(
  WidgetTester tester, {
  FakeTemplateStore? templates,
}) async {
  await openEditor(tester, texts: one.texts, templates: templates);
  await lineAt(tester, 100);
  await tester.tapAt(centerOf(tester, const TextLook()));
  await tester.pumpAndSettle();
}

/// 開樣式面板、切到模板分頁。
Future<void> openTemplateTab(
  WidgetTester tester, {
  FakeTemplateStore? templates,
}) async {
  await openSelected(tester, templates: templates);
  await press(tester, 'text-style');
  await press(tester, 'style-tab-template');
}

TextLook look(WidgetTester tester) => timelineState(tester).texts.single.look;

int shownColor(WidgetTester tester) => overlayLooks(tester).single.color;

Future<void> confirm(WidgetTester tester) => press(tester, 'confirm-ok');

FakeTemplateStore withTemplates(TemplateData data) =>
    FakeTemplateStore()..stored = data;

void main() {
  group('模板分頁', () {
    testWidgets('沒有模板：顯示提示，只有「預設樣式」和「＋ 存成模板」', (tester) async {
      await openTemplateTab(tester);
      expect(key('template-empty'), findsOneWidget);
      expect(key('template-default'), findsOneWidget);
      expect(key('template-save'), findsOneWidget);
    });

    testWidgets('有模板：照順序列出，名字用模板的顏色畫', (tester) async {
      final data = const TemplateData().add(yellow).add(white);
      await openTemplateTab(tester, templates: withTemplates(data));
      expect(key('template-模板1'), findsOneWidget);
      expect(key('template-模板2'), findsOneWidget);
      expect(key('template-empty'), findsNothing);
      final text = tester.widget<Text>(
        find.descendant(of: key('template-模板1'), matching: find.byType(Text)),
      );
      expect(text.style!.color, const Color(0xFFFFD400));
      expect(
        tester.getTopLeft(key('template-模板1')).dx <
            tester.getTopLeft(key('template-模板2')).dx,
        isTrue,
      );
    });

    testWidgets('存檔壞掉：顯示完整錯誤和清空鈕；時間軸和文字照常', (tester) async {
      final fake = FakeTemplateStore()
        ..loadError = const TimelineFormatException('第 1 個模板少了 name');
      await openTemplateTab(tester, templates: fake);
      expect(find.textContaining('模板的存檔讀不懂：第 1 個模板少了 name'), findsOneWidget);
      expect(key('template-clear'), findsOneWidget);
      expect(timelineState(tester).texts, hasLength(1));
      expect(timelineState(tester).error, isNull);
    });

    testWidgets('清空模板：要確認；取消什麼都不動，確定才清', (tester) async {
      final fake = FakeTemplateStore()
        ..loadError = const TimelineFormatException('壞了');
      await openTemplateTab(tester, templates: fake);
      await press(tester, 'template-clear');
      await press(tester, 'confirm-cancel');
      expect(key('template-clear'), findsOneWidget);
      expect(fake.loadError, isNotNull);

      await press(tester, 'template-clear');
      await confirm(tester);
      expect(key('template-clear'), findsNothing);
      expect(key('template-error'), findsNothing);
      expect(fake.loadError, isNull);
      expect(key('template-empty'), findsOneWidget);
    });

    testWidgets('存檔壞掉時按「存成模板」：顯示錯誤，壞掉的不被覆蓋', (tester) async {
      final fake = FakeTemplateStore()
        ..loadError = const TimelineFormatException('壞了');
      await openTemplateTab(tester, templates: fake);
      await press(tester, 'template-save');
      expect(find.textContaining('存模板失敗'), findsOneWidget);
      expect(fake.saves, 0);
    });
  });

  group('存成模板', () {
    testWidgets('按一下就存：清單多一格「模板1」，再按多「模板2」', (tester) async {
      await openTemplateTab(tester);
      await press(tester, 'template-save');
      expect(key('template-模板1'), findsOneWidget);
      await press(tester, 'template-save');
      expect(key('template-模板2'), findsOneWidget);
      expect(templateStore.stored.templates, hasLength(2));
    });

    testWidgets('存的是預覽上現在的樣子（含還沒按 ✓ 的改動）', (tester) async {
      await openSelected(tester);
      await press(tester, 'text-style');
      await press(tester, 'swatch-FFD400');
      await press(tester, 'style-tab-template');
      await press(tester, 'template-save');
      expect(templateStore.stored.templates.single.look.color, 0xFFD400);
      // 文字本身還沒存
      expect(look(tester).color, 0xFFFFFF);
    });

    testWidgets('存完按 ✕：文字還原，模板留著', (tester) async {
      await openSelected(tester);
      await press(tester, 'text-style');
      await press(tester, 'swatch-FFD400');
      await press(tester, 'style-tab-template');
      await press(tester, 'template-save');
      await press(tester, 'style-cancel');
      expect(look(tester).color, 0xFFFFFF);
      expect(templateStore.stored.templates, hasLength(1));
    });

    testWidgets('存檔失敗：顯示完整錯誤，清單不變，面板草稿還在', (tester) async {
      final fake = FakeTemplateStore()..saveError = StateError('磁碟滿了');
      await openSelected(tester, templates: fake);
      await press(tester, 'text-style');
      await press(tester, 'swatch-FFD400');
      await press(tester, 'style-tab-template');
      await press(tester, 'template-save');
      expect(find.textContaining('存模板失敗：Bad state: 磁碟滿了'), findsOneWidget);
      expect(key('template-模板1'), findsNothing);
      expect(shownColor(tester), 0xFFD400);
      expect(textState(tester).panel, isTrue);
    });
  });

  group('套用模板', () {
    final data = const TemplateData().add(yellow);

    testWidgets('點模板：預覽馬上變；文字內容、時間、軌道不變', (tester) async {
      await openTemplateTab(tester, templates: withTemplates(data));
      final before = timelineState(tester).texts.single;
      await press(tester, 'template-模板1');
      expect(overlayLooks(tester).single, yellow);
      expect(timelineState(tester).texts.single, before); // 還沒按 ✓ 不存
    });

    testWidgets('按 ✓ 存成一步：復原回到套用前，重做又回來；變成目前模板', (tester) async {
      await openTemplateTab(tester, templates: withTemplates(data));
      await press(tester, 'template-模板1');
      await press(tester, 'style-confirm');
      final item = timelineState(tester).texts.single;
      expect(item.look, yellow);
      expect(item.text, '甲');
      expect(templateStore.stored.current, '模板1');

      await press(tester, 'undo');
      expect(look(tester), const TextLook());
      await press(tester, 'redo');
      expect(look(tester), yellow);
    });

    testWidgets('按 ✕：還原，目前模板不變', (tester) async {
      await openTemplateTab(tester, templates: withTemplates(data));
      await press(tester, 'template-模板1');
      await press(tester, 'style-cancel');
      expect(look(tester), const TextLook());
      expect(templateStore.stored.current, isNull);
    });

    testWidgets('點「預設樣式」再按 ✓：樣式回到預設，目前模板變成沒有', (tester) async {
      final fake = withTemplates(data.setCurrent('模板1'));
      await openTemplateTab(tester, templates: fake);
      await press(tester, 'template-default');
      await press(tester, 'style-confirm');
      expect(fake.stored.current, isNull);
    });

    testWidgets('打勾的是按 ✓ 後會變成目前模板的那一格', (tester) async {
      final fake = withTemplates(data.add(white).setCurrent('模板1'));
      await openTemplateTab(tester, templates: fake);
      BoxBorder? border(String k) =>
          (tester
                      .widget<Container>(
                        find.descendant(
                          of: key(k),
                          matching: find.byType(Container),
                        ),
                      )
                      .decoration!
                  as BoxDecoration)
              .border;
      Color edge(String k) => (border(k)! as Border).top.color;
      expect(edge('template-模板1'), Colors.white);
      expect(edge('template-模板2'), Colors.transparent);
      await press(tester, 'template-模板2');
      expect(edge('template-模板1'), Colors.transparent);
      expect(edge('template-模板2'), Colors.white);
    });
  });

  group('新增文字用目前模板', () {
    Future<void> addText(WidgetTester tester, TemplateData data) async {
      await openEditor(tester, templates: withTemplates(data));
      await lineAt(tester, 100);
      await press(tester, 'text-add');
      await tester.enterText(key('text-edit-field'), '新');
      await tester.pump();
      await tester.tap(key('text-edit-done'));
      await tester.pumpAndSettle();
    }

    testWidgets('有目前模板：新句子用它的樣式', (tester) async {
      await addText(tester, const TemplateData().add(yellow).setCurrent('模板1'));
      expect(look(tester), yellow);
    });

    testWidgets('目前是預設樣式：新句子用預設', (tester) async {
      await addText(tester, const TemplateData().add(yellow));
      expect(look(tester), const TextLook());
    });

    testWidgets('模板存檔壞掉：新句子用預設，文字照樣加得進去', (tester) async {
      await openEditor(
        tester,
        templates: FakeTemplateStore()
          ..loadError = const TimelineFormatException('壞'),
      );
      await lineAt(tester, 100);
      await press(tester, 'text-add');
      await tester.enterText(key('text-edit-field'), '新');
      await tester.pump();
      await tester.tap(key('text-edit-done'));
      await tester.pumpAndSettle();
      expect(look(tester), const TextLook());
      expect(timelineState(tester).texts, hasLength(1));
    });

    testWidgets('模板更新後：新句子用新樣式，舊句子不變', (tester) async {
      final fake = withTemplates(
        const TemplateData().add(white).setCurrent('模板1'),
      );
      await openEditor(tester, templates: fake);
      await lineAt(tester, 100);
      Future<void> add(String text) async {
        await press(tester, 'text-add');
        await tester.enterText(key('text-edit-field'), text);
        await tester.pump();
        await tester.tap(key('text-edit-done'));
        await tester.pumpAndSettle();
      }

      await add('舊');
      fake.stored = fake.stored.update('模板1', yellow);
      await containerOf(tester)
          .read(templateControllerProvider.notifier)
          .update('模板1', yellow);
      await lineAt(tester, 400);
      await add('新');
      final texts = timelineState(tester).texts;
      expect(texts.firstWhere((t) => t.text == '舊').look, white);
      expect(texts.firstWhere((t) => t.text == '新').look, yellow);
    });
  });

  group('更新、刪除', () {
    final data = const TemplateData().add(white).setCurrent('模板1');

    Future<void> longPress(WidgetTester tester) async {
      await tester.longPress(key('template-模板1'));
      await tester.pumpAndSettle();
    }

    testWidgets('更新：要確認；取消不動；確定用預覽上的樣子，時間軸上的文字不變', (tester) async {
      final fake = withTemplates(data);
      await openTemplateTab(tester, templates: fake);
      // 先在預覽改成黃色（還沒 ✓）
      await press(tester, 'style-tab-color');
      await press(tester, 'swatch-FFD400');
      await press(tester, 'style-tab-template');

      await longPress(tester);
      await press(tester, 'template-menu-update');
      expect(find.textContaining('已經用了這個模板的文字不會變'), findsOneWidget);
      await press(tester, 'confirm-cancel');
      expect(fake.stored.templates.single.look.color, 0xFFFFFF);

      await longPress(tester);
      await press(tester, 'template-menu-update');
      await confirm(tester);
      expect(fake.stored.templates.single.look.color, 0xFFD400);
      expect(look(tester).color, 0xFFFFFF); // 文字本身沒動
    });

    testWidgets('刪除：要確認；取消不動；確定後清單少一格，目前模板回預設', (tester) async {
      final fake = withTemplates(data);
      await openTemplateTab(tester, templates: fake);
      await longPress(tester);
      await press(tester, 'template-menu-delete');
      await press(tester, 'confirm-cancel');
      expect(key('template-模板1'), findsOneWidget);

      await longPress(tester);
      await press(tester, 'template-menu-delete');
      await confirm(tester);
      expect(key('template-模板1'), findsNothing);
      expect(fake.stored.current, isNull);
    });

    testWidgets('復原紀錄沒多一筆：存、更新、刪除之後復原，退的是上一個文字操作', (tester) async {
      await openEditor(
        tester,
        texts: one.texts,
        templates: withTemplates(data),
      );
      await lineAt(tester, 100);
      await tester.tapAt(centerOf(tester, const TextLook()));
      await tester.pumpAndSettle();
      // 一個文字操作：改成黃色
      await press(tester, 'text-style');
      await press(tester, 'swatch-FFD400');
      await press(tester, 'style-confirm');
      expect(look(tester).color, 0xFFD400);

      await press(tester, 'text-style');
      await press(tester, 'style-tab-template');
      await press(tester, 'template-save');
      await longPress(tester);
      await press(tester, 'template-menu-update');
      await confirm(tester);
      await longPress(tester);
      await press(tester, 'template-menu-delete');
      await confirm(tester);
      await press(tester, 'style-cancel');

      await press(tester, 'undo');
      expect(look(tester), const TextLook()); // 退回「改成黃色」之前
      expect(timelineState(tester).canUndo, isFalse);
    });

    testWidgets('更新存檔失敗：顯示完整錯誤，清單維持原樣', (tester) async {
      final fake = withTemplates(data);
      await openTemplateTab(tester, templates: fake);
      fake.saveError = StateError('磁碟滿了');
      await longPress(tester);
      await press(tester, 'template-menu-delete');
      await confirm(tester);
      expect(find.textContaining('刪除模板失敗'), findsOneWidget);
      expect(key('template-模板1'), findsOneWidget);
    });
  });

  testWidgets('面板開著時，其他剪輯按鈕還是停用', (tester) async {
    await openTemplateTab(tester);
    expect(enabled(tester, 'text-add'), isFalse);
  });
}
