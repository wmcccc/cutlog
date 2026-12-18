// 時間戳的選取、樣式草稿、✓／✕、開關（跟文字共用樣式面板；`specs/product.md`「時間戳」）。
import 'package:app/logic/clip.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/text_template.dart';
import 'package:app/logic/timestamp.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/template_controller.dart';
import 'package:app/ui/text_edit_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_trim.dart';

const a = Clip(file: '/data/a.mp4', start: 0, end: 600);
const b = Clip(file: '/data/b.mp4', start: 0, end: 240);

void main() {
  late FakeTimelineStore store;
  late FakeTemplateStore templates;
  late ProviderContainer container;

  TextEditState text() => container.read(textEditControllerProvider);
  TextEditController edit() =>
      container.read(textEditControllerProvider.notifier);
  TimelineState timeline() => container.read(timelineControllerProvider);
  TimelineController tl() =>
      container.read(timelineControllerProvider.notifier);
  TimestampSettings stamp() => timeline().timestamp;

  Future<void> open({
    List<Clip> clips = const [a, b],
    TimestampSettings settings = const TimestampSettings(),
  }) async {
    store = FakeTimelineStore()
      ..stored = clips
      ..storedTimestamp = settings;
    templates = FakeTemplateStore();
    container = ProviderContainer.test(
      overrides: [
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (args, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => okResult(args, probeJson()),
          ),
        ),
        ...trimOverrides(store: store, templates: templates),
      ],
    );
    container.listen(textEditControllerProvider, (_, _) {});
    container.listen(timelineControllerProvider, (_, _) {});
    await tl().load();
    await Future<void>.delayed(Duration.zero);
  }

  Future<void> withText() async {
    await edit().add(10);
    await edit().finish('字');
  }

  group('選取', () {
    test('選時間戳：不是文字、也沒有文字被選', () async {
      await open();
      await withText();
      edit().selectStamp();
      expect(text().stamp, isTrue);
      expect(text().selected, isNull);
      expect(text().selectedItem, isNull);
    });

    test('選文字會取消選時間戳；選時間戳會取消選文字', () async {
      await open();
      await withText();
      edit().selectStamp();
      edit().select(0);
      expect(text().stamp, isFalse);
      expect(text().selected, 0);
      edit().selectStamp();
      expect(text().selected, isNull);
      expect(text().stamp, isTrue);
    });

    test('選時間戳會取消選片段', () async {
      await open();
      await container.read(importControllerProvider.notifier).open(0);
      edit().selectStamp();
      expect(container.read(importControllerProvider), isA<ImportIdle>());
    });

    test('選了片段：取消選時間戳', () async {
      await open();
      edit().selectStamp();
      await container.read(importControllerProvider.notifier).open(0);
      expect(text().stamp, isFalse);
    });

    test('時間戳關著時不能選（程式錯誤）', () async {
      await open(settings: const TimestampSettings(enabled: false));
      expect(edit().selectStamp, throwsStateError);
    });

    test('沒有片段時不能選', () async {
      await open(clips: const []);
      expect(edit().selectStamp, throwsStateError);
    });

    test('deselect 取消選取', () async {
      await open();
      edit().selectStamp();
      edit().deselect();
      expect(text().stamp, isFalse);
    });

    test('選取中時間戳被關掉（按鈕、復原）：取消選取、面板收起', () async {
      await open();
      edit().selectStamp();
      edit().openPanel();
      await tl().setTimestamp(const TimestampSettings(enabled: false));
      expect(text().stamp, isFalse);
      expect(text().panel, isFalse);
    });

    test('選取中時間軸變空：取消選取', () async {
      await open(clips: const [a]);
      edit().selectStamp();
      await tl().remove(0, a);
      expect(text().stamp, isFalse);
    });

    test('選取中復原／重做別的操作：還是選著', () async {
      await open();
      edit().selectStamp();
      await tl().append(a);
      await tl().undo();
      expect(text().stamp, isTrue);
      await tl().redo();
      expect(text().stamp, isTrue);
    });
  });

  group('樣式草稿', () {
    test('沒開面板：拖動只改草稿，放開存一步，可復原', () async {
      await open();
      edit().selectStamp();
      edit().previewLook(defaultTimestampLook.copyWith(x: 0.3, y: 0.2));
      expect(text().draft!.x, 0.3);
      expect(stamp().look, defaultTimestampLook, reason: '還沒存');
      await edit().commitLook();
      expect(stamp().look.x, 0.3);
      expect(store.storedTimestamp.look.y, 0.2);
      expect(text().draft, isNull);
      expect(timeline().canUndo, isTrue);
      await tl().undo();
      expect(stamp().look, defaultTimestampLook);
    });

    test('放開時跟原本一樣：不存、不留復原紀錄', () async {
      await open();
      edit().selectStamp();
      edit().previewLook(defaultTimestampLook);
      await edit().commitLook();
      expect(timeline().canUndo, isFalse);
    });

    test('超出範圍的停在邊界', () async {
      await open();
      edit().selectStamp();
      edit().previewLook(defaultTimestampLook.copyWith(x: 9, size: 1));
      expect(text().draft!.x, maxTextPosition);
      expect(text().draft!.size, minTextSize);
    });

    test('沒選取就改樣式：丟錯', () async {
      await open();
      expect(() => edit().previewLook(const TextLook()), throwsStateError);
    });

    test('回到預設位置：只改位置，其他不動', () async {
      await open(
        settings: TimestampSettings(
          look: defaultTimestampLook.copyWith(x: 2, y: -1, size: 90),
        ),
      );
      edit().selectStamp();
      await edit().centerSelected();
      expect(stamp().look.x, defaultTimestampLook.x);
      expect(stamp().look.y, defaultTimestampLook.y);
      expect(stamp().look.size, 90);
    });

    test('已經在預設位置：回到預設位置不留紀錄', () async {
      await open();
      edit().selectStamp();
      await edit().centerSelected();
      expect(timeline().canUndo, isFalse);
    });
  });

  group('樣式面板 ✓／✕', () {
    test('面板開著：改動留在草稿，✓ 才存成一步', () async {
      await open();
      edit().selectStamp();
      edit().openPanel();
      expect(text().panel, isTrue);
      edit().previewLook(defaultTimestampLook.copyWith(color: 0xFF0000));
      await edit().commitLook();
      expect(stamp().look.color, 0xFFFFFF, reason: '面板開著放開也不存');
      await edit().confirmPanel();
      expect(stamp().look.color, 0xFF0000);
      expect(text().panel, isFalse);
      expect(text().stamp, isTrue, reason: '✓ 後還是選著');
      await tl().undo();
      expect(stamp().look.color, 0xFFFFFF, reason: '一次復原回到改之前');
    });

    test('✕：全部還原，面板收起，還是選著', () async {
      await open();
      edit().selectStamp();
      edit().openPanel();
      edit().previewLook(defaultTimestampLook.copyWith(size: 120));
      edit().cancelPanel();
      expect(text().panel, isFalse);
      expect(text().draft, isNull);
      expect(text().stamp, isTrue);
      expect(stamp().look.size, defaultTimestampLook.size);
      expect(timeline().canUndo, isFalse);
    });

    test('✓ 什麼都沒改：不存、不留復原紀錄', () async {
      await open();
      edit().selectStamp();
      edit().openPanel();
      await edit().confirmPanel();
      expect(timeline().canUndo, isFalse);
      expect(text().panel, isFalse);
    });

    test('面板開著：其他剪輯按鈕要停用（textStyleOpen 為 true）', () async {
      await open();
      edit().selectStamp();
      expect(container.read(textStyleOpenProvider), isFalse);
      edit().openPanel();
      expect(container.read(textStyleOpenProvider), isTrue);
    });

    test('存檔失敗：顯示完整錯誤，面板和草稿留著，之後可以再按', () async {
      await open();
      edit().selectStamp();
      edit().openPanel();
      edit().previewLook(defaultTimestampLook.copyWith(size: 120));
      store.saveError = StateError('磁碟滿了');
      await edit().confirmPanel();
      expect(text().error, allOf(contains('磁碟滿了'), contains('存樣式失敗')));
      expect(text().panel, isTrue);
      expect(text().draft!.size, 120);
      store.saveError = null;
      await edit().confirmPanel();
      expect(stamp().look.size, 120);
      expect(text().error, isNull);
    });

    test('點空白處：面板開著先 ✓ 存起來，再取消選取', () async {
      await open();
      edit().selectStamp();
      edit().openPanel();
      edit().previewLook(defaultTimestampLook.copyWith(size: 120));
      await edit().tapBlank();
      expect(stamp().look.size, 120);
      expect(text().stamp, isFalse);
    });

    test('點空白處：存不了就什麼都不收', () async {
      await open();
      edit().selectStamp();
      edit().openPanel();
      edit().previewLook(defaultTimestampLook.copyWith(size: 120));
      store.saveError = StateError('壞了');
      await edit().tapBlank();
      expect(text().stamp, isTrue);
      expect(text().panel, isTrue);
    });

    test('改字（⌨）對時間戳沒作用', () async {
      await open();
      edit().selectStamp();
      edit().startEdit();
      expect(text().editing, isNull);
    });
  });

  group('面板開著換選別的', () {
    test('時間戳面板開著，點某句文字：先存時間戳，再選那句', () async {
      await open();
      await withText();
      edit().selectStamp();
      edit().openPanel();
      edit().previewLook(defaultTimestampLook.copyWith(size: 120));
      await edit().selectItem(0);
      expect(stamp().look.size, 120);
      expect(text().stamp, isFalse);
      expect(text().selected, 0);
    });

    test('文字面板開著，點時間戳：先存那句文字，再選時間戳', () async {
      await open();
      await withText();
      edit().select(0);
      edit().openPanel();
      edit().previewLook(timeline().texts[0].look.copyWith(size: 120));
      await edit().selectStampItem();
      expect(timeline().texts[0].look.size, 120);
      expect(text().stamp, isTrue);
      expect(text().selected, isNull);
    });

    test('存不了就留在原處', () async {
      await open();
      await withText();
      edit().selectStamp();
      edit().openPanel();
      edit().previewLook(defaultTimestampLook.copyWith(size: 120));
      store.saveError = StateError('壞了');
      await edit().selectItem(0);
      expect(text().stamp, isTrue);
      expect(text().panel, isTrue);
    });

    test('點自己：什麼都不變', () async {
      await open();
      edit().selectStamp();
      edit().openPanel();
      await edit().selectStampItem();
      expect(text().stamp, isTrue);
      expect(text().panel, isTrue);
    });

    test('沒開面板：點時間戳馬上選', () async {
      await open();
      await edit().selectStampItem();
      expect(text().stamp, isTrue);
    });
  });

  group('模板', () {
    const bottomWhite = TextLook(y: 0.9, size: 40);

    test('套用模板：整組樣式複製（含位置）；✓ 才存', () async {
      await open();
      edit().selectStamp();
      edit().openPanel();
      edit().previewTemplate('模板1', bottomWhite);
      expect(text().draft, bottomWhite);
      expect(stamp().look, defaultTimestampLook);
      await edit().confirmPanel();
      expect(stamp().look, bottomWhite);
      expect(stamp().enabled, isTrue, reason: '開關不受影響');
    });

    test('✓ 後「目前模板」不變（時間戳不變成目前模板）', () async {
      await open();
      templates.stored = const TemplateData(
        templates: [TextTemplate('模板1', bottomWhite)],
        current: '模板1',
      );
      edit().selectStamp();
      edit().openPanel();
      edit().previewTemplate('模板1', bottomWhite);
      await edit().confirmPanel();
      expect(templates.saves, 0, reason: '沒寫過模板存檔');
      expect(templates.stored.current, '模板1');
      expect(text().draftTemplate, isNull);
    });

    test('新增文字：不受時間戳樣式影響，照舊用目前模板', () async {
      await open(
        settings: TimestampSettings(
          look: defaultTimestampLook.copyWith(color: 0xFF0000),
        ),
      );
      await withText();
      expect(timeline().texts.single.look, const TextLook());
    });

    test('✕：丟掉套用的模板', () async {
      await open();
      edit().selectStamp();
      edit().openPanel();
      edit().previewTemplate('模板1', bottomWhite);
      edit().cancelPanel();
      expect(stamp().look, defaultTimestampLook);
      expect(text().draftTemplate, isNull);
    });

    test('存成模板用的是時間戳現在的樣子（含還沒 ✓ 的）', () async {
      await open();
      edit().selectStamp();
      edit().openPanel();
      edit().previewLook(defaultTimestampLook.copyWith(size: 99));
      expect(edit().workingLook!.size, 99);
      final tpl = container.read(templateControllerProvider.notifier);
      await tpl.ensureLoaded();
      await tpl.save(edit().workingLook!);
      expect(templates.stored.templates.single.look.size, 99);
    });
  });

  group('刪除（紅色 ✕）＝關掉時間戳', () {
    test('關掉、取消選取、可復原', () async {
      await open();
      edit().selectStamp();
      await edit().deleteSelected();
      expect(stamp().enabled, isFalse);
      expect(text().stamp, isFalse);
      await tl().undo();
      expect(stamp().enabled, isTrue);
    });

    test('樣式沒丟：再打開還是原來的樣子', () async {
      await open(
        settings: TimestampSettings(
          look: defaultTimestampLook.copyWith(size: 90),
        ),
      );
      edit().selectStamp();
      await edit().deleteSelected();
      await tl().setTimestamp(stamp().copyWith(enabled: true));
      expect(stamp().look.size, 90);
    });
  });
}
