// 文字的選取、編輯、樣式草稿與 ✓／✕（`docs/archive/04-text.md` 小項 2）。
import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/text_edit_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../logic/text_helpers.dart';
import '../media/fake_media_runner.dart';
import 'fake_trim.dart';

const a = Clip(file: '/data/a.mp4', start: 0, end: 600);
const b = Clip(file: '/data/b.mp4', start: 0, end: 240);

void main() {
  late FakeTimelineStore store;
  late ProviderContainer container;

  TextEditState text() => container.read(textEditControllerProvider);
  TextEditController edit() =>
      container.read(textEditControllerProvider.notifier);
  TimelineState timeline() => container.read(timelineControllerProvider);
  TimelineController tl() =>
      container.read(timelineControllerProvider.notifier);

  Future<void> open({
    List<Clip> clips = const [a, b],
    List<TextItem> texts = const [],
  }) async {
    store = FakeTimelineStore()
      ..stored = clips
      ..storedTexts = texts;
    container = ProviderContainer.test(
      overrides: [
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (args, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => okResult(args, probeJson()),
          ),
        ),
        ...trimOverrides(store: store),
      ],
    );
    container.listen(textEditControllerProvider, (_, _) {});
    container.listen(timelineControllerProvider, (_, _) {});
    await tl().load();
    await Future<void>.delayed(Duration.zero);
  }

  /// 照紅線位置加好幾句。
  Future<void> addAll(List<(String, int)> adds) async {
    for (final (t, frame) in adds) {
      await edit().add(frame);
      await edit().finish(t);
    }
  }

  List<String> spansNow() => spans(timeline().data);

  group('新增', () {
    test('沒有片段：不能加，說明原因，不進編輯', () async {
      await open(clips: const []);
      await edit().add(0);
      expect(text().editing, isNull);
      expect(text().error, contains('沒有片段'));
    });

    test('按「文字」鈕：進編輯，這時還沒存、沒有復原紀錄', () async {
      await open();
      await edit().add(100);
      expect(text().editing, isNotNull);
      expect(text().editing!.isNew, isTrue);
      expect(timeline().texts, isEmpty);
      expect(timeline().canUndo, isFalse);
      expect(store.storedTexts, isEmpty);
    });

    test('完成：從紅線那格加 3 秒、選取它、存檔、算一步復原', () async {
      await open();
      await edit().add(100);
      await edit().finish('哈囉');
      expect(spansNow(), ['哈囉 100-280 t0']);
      expect(text().editing, isNull);
      expect(text().selected, 0);
      expect(store.storedTexts, hasLength(1));
      await tl().undo();
      expect(timeline().texts, isEmpty);
    });

    test('完成時什麼都沒打（空、只有空白或換行）：當作沒加，沒有復原紀錄', () async {
      for (final empty in ['', '   ', '\n', ' \n \n']) {
        await open();
        await edit().add(100);
        await edit().finish(empty);
        expect(timeline().texts, isEmpty, reason: '"$empty"');
        expect(timeline().canUndo, isFalse, reason: '"$empty"');
        expect(text().editing, isNull);
        expect(text().selected, isNull);
        expect(text().error, isNull);
        expect(store.saved, isEmpty);
      }
    });

    test('取消：什麼都不變', () async {
      await open();
      await edit().add(100);
      edit().cancelEdit();
      expect(text().editing, isNull);
      expect(timeline().texts, isEmpty);
    });

    test('自己按的換行留在文字裡', () async {
      await open();
      await edit().add(0);
      await edit().finish('第一行\n第二行');
      expect(timeline().texts.single.text, '第一行\n第二行');
    });

    test('離片尾不到 0.1 秒：丟出原因，不留半個編輯狀態', () async {
      await open();
      await edit().add(835);
      await edit().finish('x');
      expect(text().error, contains('片尾'));
      expect(text().editing, isNull);
      expect(timeline().texts, isEmpty);
    });
  });

  group('編輯已有的文字', () {
    test('點兩下改字：帶出原本的字，完成存檔，一步復原回來', () async {
      await open();
      await addAll([('舊', 0)]);
      edit().startEdit();
      expect(text().editing!.isNew, isFalse);
      expect(text().editing!.initial, '舊');
      await edit().finish('新');
      expect(timeline().texts.single.text, '新');
      await tl().undo();
      expect(timeline().texts.single.text, '舊');
    });

    test('改成空的：等於刪掉這句，可以復原，取消選取', () async {
      await open();
      await addAll([('舊', 0)]);
      edit().startEdit();
      await edit().finish('  ');
      expect(timeline().texts, isEmpty);
      expect(text().selected, isNull);
      await tl().undo();
      expect(spansNow(), ['舊 0-180 t0']);
    });

    test('沒選取時不能編輯', () async {
      await open();
      edit().startEdit();
      expect(text().editing, isNull);
    });

    test('改的字沒變：不留復原紀錄', () async {
      await open();
      await addAll([('舊', 0)]);
      final before = store.saved.length;
      edit().startEdit();
      await edit().finish('舊');
      expect(store.saved.length, before);
    });
  });

  group('選取', () {
    test('選一句、取消', () async {
      await open();
      await addAll([('甲', 0), ('乙', 30)]);
      edit().select(0);
      expect(text().selected, 0);
      edit().deselect();
      expect(text().selected, isNull);
    });

    test('選第 99 句（沒有）：丟錯，不選', () async {
      await open();
      await addAll([('甲', 0)]);
      expect(() => edit().select(99), throwsRangeError);
    });

    test('選文字會取消選取片段；選取片段會取消選取文字', () async {
      await open();
      await addAll([('甲', 0)]);
      final imports = container.read(importControllerProvider.notifier);
      await imports.open(0);
      expect(container.read(importControllerProvider), isA<ImportLoaded>());
      edit().select(0);
      expect(container.read(importControllerProvider), isA<ImportIdle>());
      expect(text().selected, 0);
      await imports.open(1);
      expect(text().selected, isNull);
    });

    test('選取的那句被復原掉：取消選取，不會指到別句', () async {
      await open();
      await addAll([('甲', 0), ('乙', 30)]);
      edit().select(1);
      await tl().undo(); // 乙沒了
      expect(timeline().texts.map((t) => t.text), ['甲']);
      expect(text().selected, isNull);
    });

    test('前面的句子被刪掉：選取跟著原來那句（索引往前）', () async {
      await open();
      await addAll([('甲', 0), ('乙', 30)]);
      edit().select(1);
      await tl().removeText(0);
      expect(timeline().texts.map((t) => t.text), ['乙']);
      expect(text().selected, 0);
    });

    test('選取的那句所在的片段被刪掉：取消選取', () async {
      await open();
      await addAll([('甲', 650)]); // 在 b 上
      edit().select(0);
      await tl().remove(1, b);
      expect(timeline().texts, isEmpty);
      expect(text().selected, isNull);
    });

    test('時間軸變短：選取的那句整句被切掉時取消選取；只切掉一部分時還選著', () async {
      await open();
      await addAll([('甲', 700)]); // 700～840
      edit().select(0);
      await tl().replaceAt(1, b.copyWith(end: 200)); // 片尾 800
      expect(spansNow(), ['甲 700-800 t0']);
      expect(text().selected, 0);
      await tl().replaceAt(1, b.copyWith(end: 200).copyWith(end: 20));
      expect(timeline().texts, isEmpty);
      expect(text().selected, isNull);
    });

    test('按「回到畫面中間」：位置變 0.5、0.5，算一步復原', () async {
      await open();
      await addAll([('甲', 0)]);
      edit().select(0);
      edit().previewLook(timeline().texts[0].look.copyWith(x: -0.8, y: 1.9));
      await edit().commitLook();
      expect(timeline().texts[0].look.x, -0.8);
      await edit().centerSelected();
      expect(
        [timeline().texts[0].look.x, timeline().texts[0].look.y],
        [0.5, 0.5],
      );
      await tl().undo();
      expect(timeline().texts[0].look.x, -0.8);
    });

    test('刪除選取的文字：可以復原，取消選取', () async {
      await open();
      await addAll([('甲', 0)]);
      edit().select(0);
      await edit().deleteSelected();
      expect(timeline().texts, isEmpty);
      expect(text().selected, isNull);
      await tl().undo();
      expect(timeline().texts, hasLength(1));
    });
  });

  group('樣式草稿：拖動中只改預覽，放開才存一步', () {
    Future<void> oneText() async {
      await open();
      await addAll([('甲', 0)]);
      edit().select(0);
    }

    test('預覽草稿不動時間軸、不存檔、不留復原紀錄', () async {
      await oneText();
      final saves = store.saved.length;
      final look = timeline().texts[0].look;
      edit().previewLook(look.copyWith(color: 0xFF0000));
      edit().previewLook(look.copyWith(color: 0x00FF00));
      expect(text().draft!.color, 0x00FF00);
      expect(timeline().texts[0].look.color, 0xFFFFFF);
      expect(store.saved.length, saves);
    });

    test('放開：存一步，草稿清掉；復原回原本的', () async {
      await oneText();
      final look = timeline().texts[0].look;
      for (final c in [0xFF0000, 0x00FF00, 0x0000FF]) {
        edit().previewLook(look.copyWith(color: c));
      }
      await edit().commitLook();
      expect(timeline().texts[0].look.color, 0x0000FF);
      expect(text().draft, isNull);
      await tl().undo();
      expect(timeline().texts[0].look.color, 0xFFFFFF);
    });

    test('拖了又拖回原樣：不留復原紀錄', () async {
      await oneText();
      final saves = store.saved.length;
      final look = timeline().texts[0].look;
      edit().previewLook(look.copyWith(color: 0xFF0000));
      edit().previewLook(look);
      await edit().commitLook();
      expect(store.saved.length, saves);
    });

    test('取消草稿：回到原本', () async {
      await oneText();
      edit().previewLook(timeline().texts[0].look.copyWith(size: 100));
      edit().cancelLook();
      expect(text().draft, isNull);
      expect(timeline().texts[0].look.size, 56);
    });

    test('拖到範圍外就停住：位置 -1～2、大小 8～300、框寬 0.1～1、陰影位移 ±30、透明度 0～100', () async {
      await oneText();
      final look = timeline().texts[0].look;
      edit().previewLook(
        look.copyWith(
          x: -5,
          y: 9,
          size: 1000,
          width: 3,
          shadowX: 99,
          shadowY: -99,
          shadowOpacity: 500,
        ),
      );
      var d = text().draft!;
      expect([d.x, d.y, d.size, d.width], [-1, 2, 300, 1]);
      expect([d.shadowX, d.shadowY, d.shadowOpacity], [30, -30, 100]);
      edit().previewLook(
        look.copyWith(x: 7, y: -7, size: 1, width: 0, shadowOpacity: -3),
      );
      d = text().draft!;
      expect([d.x, d.y, d.size, d.width, d.shadowOpacity], [2, -1, 8, 0.1, 0]);
    });

    test('沒選取時不能預覽草稿', () async {
      await open();
      await addAll([('甲', 0)]);
      edit().deselect(); // 新加完會自動選取
      expect(() => edit().previewLook(const TextLook()), throwsStateError);
    });

    test('取消選取時，沒放開的草稿丟掉', () async {
      await oneText();
      edit().previewLook(timeline().texts[0].look.copyWith(size: 100));
      edit().deselect();
      expect(text().draft, isNull);
      expect(timeline().texts[0].look.size, 56);
    });

    test('存檔失敗：顯示完整錯誤，時間軸跟存檔都沒變，草稿也丟掉', () async {
      await oneText();
      store.saveError = StateError('磁碟滿了');
      edit().previewLook(timeline().texts[0].look.copyWith(color: 0xFF0000));
      await edit().commitLook();
      expect(text().error, contains('磁碟滿了'));
      expect(timeline().texts[0].look.color, 0xFFFFFF);
      expect(store.storedTexts[0].look.color, 0xFFFFFF);
      expect(text().draft, isNull);
    });
  });

  group('樣式編輯：✓ 才存、✕ 全部還原', () {
    Future<void> panelOn({int texts = 1}) async {
      await open();
      await addAll([('甲', 0), if (texts > 1) ('乙', 300)]);
      edit().select(0);
      edit().openPanel();
    }

    TextLook look0() => timeline().texts[0].look;

    test('✓：顏色、陰影、大小一起改，只存一步；復原一次全部退回', () async {
      await panelOn();
      final saves = store.saved.length;
      edit().previewLook(look0().copyWith(color: 0xFF0000));
      edit().previewLook(
        text().draft!.copyWith(shadowX: -10, shadowOpacity: 30, size: 120),
      );
      expect(store.saved.length, saves, reason: '編輯中不存');
      await edit().confirmPanel();
      expect(store.saved.length, saves + 1);
      expect(look0().color, 0xFF0000);
      expect(
        [look0().shadowX, look0().shadowOpacity, look0().size],
        [-10, 30, 120],
      );
      expect(text().panel, isFalse);
      expect(text().draft, isNull);
      expect(text().selected, 0, reason: '✓ 之後還選著');
      await tl().undo();
      expect(look0(), const TextLook());
    });

    test('✕：全部還原，沒存檔、沒有復原紀錄，面板收起', () async {
      await panelOn();
      final saves = store.saved.length;
      final undoable = timeline().canUndo;
      edit().previewLook(look0().copyWith(color: 0xFF0000, size: 200));
      edit().cancelPanel();
      expect(text().panel, isFalse);
      expect(text().draft, isNull);
      expect(look0().color, 0xFFFFFF);
      expect(store.saved.length, saves);
      expect(timeline().canUndo, undoable);
      expect(text().selected, 0);
    });

    test('什麼都沒改就按 ✓，或改了又改回原樣：不存、不多一步復原', () async {
      await panelOn();
      final saves = store.saved.length;
      await edit().confirmPanel();
      expect(store.saved.length, saves);
      edit().openPanel();
      edit().previewLook(look0().copyWith(color: 0xFF0000));
      edit().previewLook(look0());
      await edit().confirmPanel();
      expect(store.saved.length, saves);
      expect(text().panel, isFalse);
    });

    test('編輯中放開把手（commitLook）不存，草稿留著；取消拖動也不丟草稿', () async {
      await panelOn();
      final saves = store.saved.length;
      edit().previewLook(look0().copyWith(size: 100));
      await edit().commitLook();
      expect(store.saved.length, saves);
      expect(text().draft!.size, 100);
      edit().cancelLook();
      expect(text().draft!.size, 100);
    });

    test('沒開面板時維持舊規則：放開就存一步', () async {
      await open();
      await addAll([('甲', 0)]);
      edit().select(0);
      edit().previewLook(look0().copyWith(size: 100));
      await edit().commitLook();
      expect(look0().size, 100);
    });

    test('沒選取時打不開；取消選取時一起收起、草稿和改字也丟掉', () async {
      await open();
      edit().openPanel();
      expect(text().panel, isFalse);
      await addAll([('甲', 0)]);
      edit().select(0);
      edit().openPanel();
      edit().previewLook(look0().copyWith(size: 100));
      edit().startEdit();
      await edit().finish('改過');
      edit().deselect();
      expect(text().panel, isFalse);
      expect(text().draft, isNull);
      expect(text().draftText, isNull);
      expect(timeline().texts[0].text, '甲');
    });

    group('改字（⌨）', () {
      test('編輯中改字：先記成草稿，時間軸沒變；再開時帶出草稿的字', () async {
        await panelOn();
        final saves = store.saved.length;
        edit().startEdit();
        expect(text().editing!.initial, '甲');
        await edit().finish('你好');
        expect(text().draftText, '你好');
        expect(timeline().texts[0].text, '甲');
        expect(store.saved.length, saves);
        expect(text().panel, isTrue, reason: '改完字回到樣式編輯');
        edit().startEdit();
        expect(text().editing!.initial, '你好');
      });

      test('✓：改字＋樣式合成一步；復原一次都回去', () async {
        await panelOn();
        final saves = store.saved.length;
        edit().previewLook(look0().copyWith(color: 0xFF0000));
        edit().startEdit();
        await edit().finish('你好');
        await edit().confirmPanel();
        expect(store.saved.length, saves + 1);
        expect(timeline().texts[0].text, '你好');
        expect(look0().color, 0xFF0000);
        expect(text().draftText, isNull);
        await tl().undo();
        expect(timeline().texts[0].text, '甲');
        expect(look0().color, 0xFFFFFF);
      });

      test('只改字沒改樣式，✓ 也存；字改回原樣就不存', () async {
        await panelOn();
        final saves = store.saved.length;
        edit().startEdit();
        await edit().finish('乙乙');
        await edit().confirmPanel();
        expect(timeline().texts[0].text, '乙乙');
        expect(store.saved.length, saves + 1);
        edit().openPanel();
        edit().startEdit();
        await edit().finish('乙乙');
        await edit().confirmPanel();
        expect(store.saved.length, saves + 1);
      });

      test('✕：改的字也還原', () async {
        await panelOn();
        edit().startEdit();
        await edit().finish('你好');
        edit().cancelPanel();
        expect(timeline().texts[0].text, '甲');
        expect(text().draftText, isNull);
      });

      test('改成空的（只有空白或換行）再 ✓：刪掉這句，一步，復原回到原本的字和樣式', () async {
        await panelOn();
        edit().previewLook(look0().copyWith(color: 0xFF0000));
        edit().startEdit();
        await edit().finish(' \n ');
        await edit().confirmPanel();
        expect(timeline().texts, isEmpty);
        expect(text().selected, isNull);
        expect(text().panel, isFalse);
        await tl().undo();
        expect(timeline().texts[0].text, '甲');
        expect(look0().color, 0xFFFFFF);
      });

      test('編輯中取消打字視窗：什麼都不變', () async {
        await panelOn();
        edit().startEdit();
        edit().cancelEdit();
        expect(text().editing, isNull);
        expect(text().draftText, isNull);
        expect(text().panel, isTrue);
      });
    });

    group('編輯中點另一句', () {
      test('前一句先照 ✓ 存起來，再選新的那句，面板收起', () async {
        await panelOn(texts: 2);
        edit().previewLook(look0().copyWith(color: 0xFF0000));
        await edit().selectItem(1);
        expect(look0().color, 0xFF0000);
        expect(text().selected, 1);
        expect(text().panel, isFalse);
        expect(text().draft, isNull);
      });

      test('前一句被改成空的而刪掉：新選的還是原本點的那句（索引往前）', () async {
        await panelOn(texts: 2);
        edit().startEdit();
        await edit().finish('');
        await edit().selectItem(1);
        expect(timeline().texts.map((t) => t.text), ['乙']);
        expect(text().selected, 0);
      });

      test('點的就是正在編輯的那句：什麼都不變', () async {
        await panelOn(texts: 2);
        edit().previewLook(look0().copyWith(size: 100));
        await edit().selectItem(0);
        expect(text().panel, isTrue);
        expect(text().draft!.size, 100);
      });

      test('沒開面板：馬上選（同步）', () async {
        await open();
        await addAll([('甲', 0), ('乙', 300)]);
        edit().deselect();
        unawaited(edit().selectItem(1));
        expect(text().selected, 1);
      });

      test('前一句存不了：顯示錯誤，面板和草稿留著，不換選取', () async {
        await panelOn(texts: 2);
        edit().previewLook(look0().copyWith(size: 100));
        store.saveError = StateError('磁碟滿了');
        await edit().selectItem(1);
        expect(text().error, contains('磁碟滿了'));
        expect(text().selected, 0);
        expect(text().panel, isTrue);
        expect(text().draft!.size, 100);
      });
    });

    test('✓ 存檔失敗：完整錯誤、時間軸沒變、面板和草稿留著，排除原因後可以再按', () async {
      await panelOn();
      edit().previewLook(look0().copyWith(color: 0xFF0000));
      store.saveError = StateError('磁碟滿了');
      await edit().confirmPanel();
      expect(text().error, contains('磁碟滿了'));
      expect(look0().color, 0xFFFFFF);
      expect(store.storedTexts[0].look.color, 0xFFFFFF);
      expect(text().panel, isTrue);
      expect(text().draft!.color, 0xFF0000);
      store.saveError = null;
      await edit().confirmPanel();
      expect(look0().color, 0xFF0000);
      expect(text().error, isNull);
      expect(text().panel, isFalse);
    });

    test('編輯中按紅色 ✕ 刪除：面板收起；復原回到原本的樣式（不是草稿）', () async {
      await panelOn();
      edit().previewLook(look0().copyWith(color: 0xFF0000));
      await edit().deleteSelected();
      expect(timeline().texts, isEmpty);
      expect(text().panel, isFalse);
      expect(text().draft, isNull);
      await tl().undo();
      expect(look0().color, 0xFFFFFF);
    });

    test('編輯中文字被別的動作弄不見：面板收起、草稿丟掉，不存錯、不當掉', () async {
      await panelOn();
      edit().previewLook(look0().copyWith(color: 0xFF0000));
      edit().startEdit();
      await edit().finish('你好');
      await tl().undo(); // 把這句加文字的那一步復原掉
      expect(timeline().texts, isEmpty);
      expect(text().selected, isNull);
      expect(text().panel, isFalse);
      expect(text().draft, isNull);
      expect(text().draftText, isNull);
      await edit().confirmPanel(); // 沒事可做，不丟錯
      expect(store.storedTexts, isEmpty);
    });

    group('點空白處', () {
      test('樣式編輯中：先照 ✓ 存起來，再取消選取', () async {
        await panelOn();
        edit().previewLook(look0().copyWith(color: 0xFF0000));
        await edit().tapBlank();
        expect(look0().color, 0xFF0000);
        expect(text().selected, isNull);
        expect(text().panel, isFalse);
      });

      test('沒開面板：就是取消選取', () async {
        await open();
        await addAll([('甲', 0)]);
        await edit().tapBlank();
        expect(text().selected, isNull);
      });

      test('存不了：面板、草稿、選取都留著，顯示錯誤', () async {
        await panelOn();
        edit().previewLook(look0().copyWith(color: 0xFF0000));
        store.saveError = StateError('磁碟滿了');
        await edit().tapBlank();
        expect(text().error, contains('磁碟滿了'));
        expect(text().selected, 0);
        expect(text().panel, isTrue);
        expect(text().draft!.color, 0xFF0000);
      });

      test('什麼都沒改：只是取消選取，不存', () async {
        await panelOn();
        final saves = store.saved.length;
        await edit().tapBlank();
        expect(text().selected, isNull);
        expect(store.saved.length, saves);
      });
    });

    test('編輯中時間軸被改（同一句還在）：草稿丟掉但面板和選取留著', () async {
      await panelOn();
      edit().previewLook(look0().copyWith(color: 0xFF0000));
      await tl().updateText(0, look: look0().copyWith(size: 90));
      expect(text().selected, 0);
      expect(text().draft, isNull);
      expect(text().panel, isTrue);
    });
  });
}
