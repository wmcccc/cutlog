// 文字的選取、編輯、樣式草稿、常用色（`specs/04-text.md` 小項 2）。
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

  group('面板', () {
    test('打開、收起；取消選取時一起收起', () async {
      await open();
      await addAll([('甲', 0)]);
      edit().select(0);
      edit().openPanel();
      expect(text().panel, isTrue);
      edit().closePanel();
      expect(text().panel, isFalse);
      edit().openPanel();
      edit().deselect();
      expect(text().panel, isFalse);
    });

    test('沒選取時打不開', () async {
      await open();
      edit().openPanel();
      expect(text().panel, isFalse);
    });
  });

  group('常用色', () {
    test('一開始從存檔讀進來', () async {
      await open();
      store.storedFavorites = [0xFF0000];
      await edit().loadFavorites();
      expect(text().favorites, [0xFF0000]);
    });

    test('收藏、刪除都存檔；滿 36 個擠掉最舊的', () async {
      await open();
      for (var i = 1; i <= 37; i++) {
        await edit().addFavorite(i);
      }
      expect(text().favorites, hasLength(36));
      expect(text().favorites.first, 2);
      expect(store.storedFavorites, text().favorites);
      await edit().removeFavorite(2);
      expect(text().favorites, hasLength(35));
    });

    test('存檔壞掉：顯示完整錯誤，不當成沒有常用色', () async {
      await open();
      store.favoriteError = const FormatException('常用色壞了');
      await edit().loadFavorites();
      expect(text().favoriteError, contains('常用色壞了'));
      await edit().addFavorite(1);
      expect(text().favorites, isEmpty);
      expect(text().favoriteError, isNotNull);
    });

    test('時間軸清空，常用色還在', () async {
      await open();
      await edit().addFavorite(0xABCDEF);
      await tl().clear();
      expect(text().favorites, [0xABCDEF]);
    });
  });
}
