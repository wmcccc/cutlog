// 匯入字型的流程：開 app 載入、匯入、刪除（`docs/archive/04-text.md` 小項 6）。
import 'dart:io';

import 'package:app/logic/clip.dart';
import 'package:app/logic/text_font.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/text_template.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:app/logic/timestamp.dart';
import 'package:app/media/text_fonts.dart';
import 'package:app/ui/font_controller.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/template_controller.dart';
import 'package:app/ui/text_edit_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';
import '../media/fake_media_runner.dart';
import 'fake_trim.dart';

Uint8List bytesOf(String name) =>
    File('test/fixtures/fonts/$name').readAsBytesSync();

const a = Clip(file: '/data/a.mp4', start: 0, end: 1200);
const uriTtf = 'content://docs/ttf';
const uriOtf = 'content://docs/otf';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeContentVideos content;
  late FakeFontStore fontStore;
  late FakeTemplateStore templates;
  late FakeTimelineStore timelineStore;
  late ProviderContainer container;
  late String ttfId;
  late String otfId;

  FontState state() => container.read(fontControllerProvider);
  FontController fonts() => container.read(fontControllerProvider.notifier);
  TimelineController tl() =>
      container.read(timelineControllerProvider.notifier);
  TimelineData data() => container.read(timelineControllerProvider).data;

  setUp(() {
    ttfId = fontIdOf(bytesOf('t.ttf'));
    otfId = fontIdOf(bytesOf('t.otf'));
    content = FakeContentVideos()
      ..fileBytes[uriTtf] = bytesOf('t.ttf')
      ..names[uriTtf] = '手寫.ttf'
      ..fileBytes[uriOtf] = bytesOf('t.otf')
      ..names[uriOtf] = '楷書.otf';
    fontStore = FakeFontStore();
    templates = FakeTemplateStore();
    timelineStore = FakeTimelineStore()..stored = [a];
  });

  tearDown(() {
    loadedFonts.forget(ttfId);
    loadedFonts.forget(otfId);
  });

  Future<void> open() async {
    container = ProviderContainer.test(
      overrides: [
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (args, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => okResult(args, probeJson()),
          ),
        ),
        ...trimOverrides(
          store: timelineStore,
          templates: templates,
          fonts: fontStore,
          content: content,
        ),
      ],
    );
    container.listen(fontControllerProvider, (_, _) {});
    container.listen(timelineControllerProvider, (_, _) {});
    container.listen(textEditControllerProvider, (_, _) {});
    container.listen(templateControllerProvider, (_, _) {});
    await tl().load();
  }

  ImportedFont stored(String id, String uri, String name, int size) =>
      ImportedFont(id: id, name: name, uri: uri, size: size);

  Future<ImportedFont> importOne({String uri = uriTtf}) async {
    content.pickedFont = uri;
    await fonts().importFont();
    return state().fonts.last;
  }

  group('開 app 載入', () {
    test('清單裡每個字型讀完、載入後才算好；問題逐個記', () async {
      fontStore.stored = [
        stored(ttfId, uriTtf, '手寫', bytesOf('t.ttf').length),
        stored(otfId, uriOtf, '楷書', bytesOf('t.otf').length),
      ];
      await open();
      expect(state().loaded, isFalse);
      await fonts().ensureLoaded();
      expect(state().loaded, isTrue);
      expect(state().problems, isEmpty);
      expect(loadedFonts.isLoaded(ttfId), isTrue);
      expect(loadedFonts.isLoaded(otfId), isTrue);
      expect(fonts().problemFor(ttfId), isNull);
    });

    test('叫很多次只讀一次', () async {
      fontStore.stored = [stored(ttfId, uriTtf, '手寫', 1)];
      await open();
      await Future.wait([fonts().ensureLoaded(), fonts().ensureLoaded()]);
      expect(content.readCalls, [uriTtf]);
    });

    test('原檔讀不到：只有那個字型標問題，其他照常，留完整錯誤', () async {
      fontStore.stored = [
        stored(ttfId, uriTtf, '手寫', 1),
        stored(otfId, uriOtf, '楷書', 1),
      ];
      content.fileBytes.remove(uriTtf);
      await open();
      await fonts().ensureLoaded();
      expect(state().problems.keys, [ttfId]);
      expect(state().problems[ttfId], contains(uriTtf));
      expect(loadedFonts.isLoaded(ttfId), isFalse);
      expect(loadedFonts.isLoaded(otfId), isTrue);
      expect(fonts().problemFor(ttfId), contains('手寫'));
      expect(fonts().problemFor(otfId), isNull);
    });

    test('原檔還在但內容被換成壞檔：標問題', () async {
      fontStore.stored = [stored(ttfId, uriTtf, '手寫', 1)];
      content.fileBytes[uriTtf] = bytesOf('bad_trunc.ttf');
      await open();
      await fonts().ensureLoaded();
      expect(state().problems[ttfId], contains('不完整'));
      expect(loadedFonts.isLoaded(ttfId), isFalse);
    });

    test('原檔被換成另一個好的字型：內容跟匯入時不同，標問題（不能默默換字型）', () async {
      fontStore.stored = [stored(ttfId, uriTtf, '手寫', 1)];
      content.fileBytes[uriTtf] = bytesOf('t.otf');
      await open();
      await fonts().ensureLoaded();
      expect(state().problems[ttfId], contains('跟匯入時不'));
      expect(loadedFonts.isLoaded(ttfId), isFalse);
    });

    test('清單存檔讀不懂：broken、所有 u_ 字型都有問題、不能匯入', () async {
      fontStore.loadError = const TimelineFormatException('壞掉');
      await open();
      await fonts().ensureLoaded();
      expect(state().broken, isTrue);
      expect(state().error, contains('壞掉'));
      expect(fonts().problemFor('u_abc'), contains('清單存檔'));
      content.pickedFont = uriTtf;
      await fonts().importFont();
      expect(content.pickFontCalls, 0);
      expect(content.taken, isEmpty);
    });

    test('清單讀不到（不是格式問題）：留完整錯誤，字型都有問題', () async {
      fontStore.loadError = StateError('disk boom');
      await open();
      await fonts().ensureLoaded();
      expect(state().error, contains('disk boom'));
      expect(fonts().problemFor('u_abc'), isNotNull);
    });

    test('思源黑體永遠沒問題；清單裡沒有的 u_ 字型有問題；還沒讀完時有問題', () async {
      await open();
      expect(fonts().problemFor(defaultTextFont), isNull);
      expect(fonts().problemFor('u_abc'), contains('還沒讀完'));
      await fonts().ensureLoaded();
      expect(fonts().problemFor('u_abc'), contains('清單裡沒有'));
    });

    test('清空壞掉的清單之後可以匯入', () async {
      fontStore.loadError = const TimelineFormatException('壞掉');
      await open();
      await fonts().ensureLoaded();
      await fonts().clear();
      expect(state().broken, isFalse);
      expect(state().fonts, isEmpty);
      await importOne();
      expect(state().fonts, hasLength(1));
    });
  });

  group('匯入', () {
    test('成功：清單多一筆、名字是檔名去掉副檔名、載好、存了、權限留著', () async {
      await open();
      final font = await importOne();
      expect(font.id, ttfId);
      expect(font.name, '手寫');
      expect(font.uri, uriTtf);
      expect(font.size, bytesOf('t.ttf').length);
      expect(fontStore.stored, [font]);
      expect(loadedFonts.isLoaded(ttfId), isTrue);
      expect(content.held, {uriTtf});
      expect(state().error, isNull);
      expect(state().busy, isFalse);
    });

    test('四種格式都能匯入', () async {
      await open();
      for (final (name, file) in [
        ('a.ttf', 't.ttf'),
        ('b.otf', 't.otf'),
        ('c.ttc', 't.ttc'),
        ('d.woff', 't.woff'),
      ]) {
        final uri = 'content://docs/$name';
        content.fileBytes[uri] = bytesOf(file);
        content.names[uri] = name;
        content.pickedFont = uri;
        await fonts().importFont();
        expect(state().error, isNull, reason: name);
      }
      expect(state().fonts.map((f) => f.name), ['a', 'b', 'c', 'd']);
      expect(fontStore.stored, hasLength(4));
      for (final f in state().fonts) {
        addTearDown(() => loadedFonts.forget(f.id));
      }
    });

    test('名字只取最後一個點之前的部分；沒有點就整個用；系統沒給名字用「字型」', () async {
      await open();
      content.names[uriTtf] = 'my.font.v2.ttf';
      expect((await importOne()).name, 'my.font.v2');
      content.names[uriOtf] = 'NoExt';
      expect((await importOne(uri: uriOtf)).name, 'NoExt');
      content.fileBytes['content://x'] = bytesOf('t.woff');
      expect(content.names['content://x'], isNull);
      expect((await importOne(uri: 'content://x')).name, '字型');
      addTearDown(() => loadedFonts.forget(fontIdOf(bytesOf('t.woff'))));
    });

    test('在選檔畫面按取消：什麼都不變、沒拿權限', () async {
      await open();
      content.pickedFont = null;
      await fonts().importFont();
      expect(state().fonts, isEmpty);
      expect(content.taken, isEmpty);
      expect(state().error, isNull);
      expect(state().busy, isFalse);
    });

    test('選檔畫面開不起來（BUSY）：顯示完整錯誤', () async {
      await open();
      content.pickFontError = PlatformException(code: 'BUSY', message: '忙');
      await fonts().importFont();
      expect(state().error, contains('忙'));
      expect(state().fonts, isEmpty);
      expect(state().busy, isFalse);
    });

    test('拿不到長期權限：顯示完整錯誤、清單不變、沒東西要放', () async {
      await open();
      content.takeError = StateError('no permission');
      content.pickedFont = uriTtf;
      await fonts().importFont();
      expect(state().error, contains('no permission'));
      expect(state().fonts, isEmpty);
      expect(content.released, isEmpty);
      expect(fontStore.stored, isEmpty);
    });

    test('讀檔失敗：顯示完整錯誤，剛拿的權限放掉', () async {
      await open();
      content.readError = StateError('read boom');
      content.pickedFont = uriTtf;
      await fonts().importFont();
      expect(state().error, contains('read boom'));
      expect(content.released, [uriTtf]);
      expect(content.held, isEmpty);
      expect(state().fonts, isEmpty);
    });

    test('壞檔、woff2：顯示原因、不加、權限放掉', () async {
      await open();
      for (final (file, reason) in [
        ('bad_text.ttf', '不是字型'),
        ('bad_trunc.ttf', '不完整'),
        ('bad_empty.ttf', '空的'),
        ('t.woff2', '.woff2'),
      ]) {
        content.fileBytes[uriTtf] = bytesOf(file);
        content.pickedFont = uriTtf;
        await fonts().importFont();
        expect(state().error, contains(reason), reason: file);
        expect(state().fonts, isEmpty, reason: file);
        expect(content.held, isEmpty, reason: file);
      }
      expect(fontStore.stored, isEmpty);
    });

    test('存檔失敗：顯示完整錯誤、清單不變、權限放掉、字型標成沒載入', () async {
      await open();
      fontStore.saveError = StateError('save boom');
      content.pickedFont = uriTtf;
      await fonts().importFont();
      expect(state().error, contains('save boom'));
      expect(state().fonts, isEmpty);
      expect(content.held, isEmpty);
      expect(loadedFonts.isLoaded(ttfId), isFalse);
    });

    test('內容重複（換個位置選同一個字型）：說已經有了、不加、放掉剛拿的權限', () async {
      await open();
      await importOne();
      content.fileBytes['content://docs/copy'] = bytesOf('t.ttf');
      content.names['content://docs/copy'] = '副本.ttf';
      content.pickedFont = 'content://docs/copy';
      await fonts().importFont();
      expect(state().fonts, hasLength(1));
      expect(state().notice, contains('已經有了'));
      expect(state().notice, contains('手寫'));
      expect(content.released, ['content://docs/copy']);
      expect(content.held, {uriTtf});
    });

    test('同一個檔案位置再選一次：說已經有了，不放權限（不然會放掉正在用的）', () async {
      await open();
      await importOne();
      content.pickedFont = uriTtf;
      await fonts().importFont();
      expect(state().notice, contains('已經有了'));
      expect(content.released, isEmpty);
      expect(content.held, {uriTtf});
    });

    test('同檔名、內容不同：兩個都加', () async {
      await open();
      content.names[uriOtf] = '手寫.ttf';
      await importOne();
      await importOne(uri: uriOtf);
      expect(state().fonts.map((f) => f.name), ['手寫', '手寫']);
      expect(displayNames(state().fonts), ['手寫', '手寫 (2)']);
    });

    test('匯入中：再按一次不會同時做兩次', () async {
      await open();
      content.pickedFont = uriTtf;
      final first = fonts().importFont();
      final second = fonts().importFont();
      await Future.wait([first, second]);
      expect(content.pickFontCalls, 1);
    });

    test('下一次動作開始時，上一次的錯誤和提示清掉', () async {
      await open();
      content.readError = StateError('read boom');
      content.pickedFont = uriTtf;
      await fonts().importFont();
      expect(state().error, isNotNull);
      content.readError = null;
      await fonts().importFont();
      expect(state().error, isNull);
    });
  });

  group('刪除', () {
    const gone = TextLook();
    late TimelineData seeded;

    Future<void> seed({bool brokenTemplates = false}) async {
      await open();
      await importOne();
      await importOne(uri: uriOtf);
      var d = const TimelineData(clips: [a]);
      d = d.addText(
        0,
        text: '甲',
        look: gone.copyWith(font: ttfId, color: 0x123456),
      );
      d = d.addText(
        100,
        text: '乙',
        look: gone.copyWith(font: otfId),
      );
      d = d.addText(200, text: '丙');
      seeded = d.withTimestamp(
        TimestampSettings(look: defaultTimestampLook.copyWith(font: ttfId)),
      );
      timelineStore
        ..storedTexts = seeded.texts
        ..storedTimestamp = seeded.timestamp;
      await tl().load();
      templates.stored = TemplateData(
        templates: [
          TextTemplate('模板1', gone.copyWith(font: ttfId)),
          TextTemplate('模板2', gone.copyWith(font: otfId)),
        ],
        current: '模板1',
      );
      if (brokenTemplates) {
        templates.loadError = const TimelineFormatException('壞');
      }
      await container.read(templateControllerProvider.notifier).ensureLoaded();
    }

    test('確認視窗用的用量：幾句、幾個模板、時間戳有沒有用', () async {
      await seed();
      final u = fonts().usageOf(ttfId);
      expect((u.texts, u.templates, u.timestamp), (1, 1, true));
      final v = fonts().usageOf(otfId);
      expect((v.texts, v.templates, v.timestamp), (1, 1, false));
    });

    test('刪除：文字、時間戳、模板都換成思源黑體，字型從清單拿掉、放掉權限', () async {
      await seed();
      final ok = await fonts().delete(ttfId);
      expect(ok, isTrue);
      expect(data().texts.map((t) => t.look.font), [
        defaultTextFont,
        otfId,
        defaultTextFont,
      ]);
      expect(data().texts.first.look.color, 0x123456);
      expect(data().timestamp.look.font, defaultTextFont);
      expect(timelineStore.storedTexts.map((t) => t.look.font), [
        defaultTextFont,
        otfId,
        defaultTextFont,
      ]);
      expect(templates.stored.templates.map((t) => t.look.font), [
        defaultTextFont,
        otfId,
      ]);
      expect(state().fonts.map((f) => f.id), [otfId]);
      expect(fontStore.stored.map((f) => f.id), [otfId]);
      expect(content.released, [uriTtf]);
      expect(content.held, {uriOtf});
      expect(loadedFonts.isLoaded(ttfId), isFalse);
      expect(state().error, isNull);
    });

    test('刪除不進復原紀錄：復原鈕狀態不變', () async {
      await seed();
      expect(container.read(timelineControllerProvider).canUndo, isFalse);
      await fonts().delete(ttfId);
      expect(container.read(timelineControllerProvider).canUndo, isFalse);
    });

    test('復原、重做都拿不回已刪的字型（紀錄裡每一步都換掉）', () async {
      await seed();
      await tl().addText(
        300,
        text: '丁',
        look: gone.copyWith(font: ttfId),
      );
      await tl().removeText(0);
      await tl().updateText(0, look: gone.copyWith(font: ttfId));
      await fonts().delete(ttfId);
      for (var i = 0; i < 3; i++) {
        await tl().undo();
        expect(
          data().texts.map((t) => t.look.font),
          isNot(contains(ttfId)),
          reason: '復原第 ${i + 1} 步',
        );
        expect(data().timestamp.look.font, isNot(ttfId));
      }
      for (var i = 0; i < 3; i++) {
        await tl().redo();
        expect(
          data().texts.map((t) => t.look.font),
          isNot(contains(ttfId)),
          reason: '重做第 ${i + 1} 步',
        );
      }
    });

    test('手機裡的原檔不動：只放權限，沒有任何刪檔的呼叫', () async {
      await seed();
      await fonts().delete(ttfId);
      // 假物件沒有「刪檔」這個方法；檔案內容還在，代表沒被動過
      expect(content.fileBytes[uriTtf], isNotNull);
    });

    test('沒人用的字型也能刪', () async {
      await seed();
      await fonts().delete(ttfId);
      await fonts().delete(otfId);
      expect(state().fonts, isEmpty);
      expect(content.held, isEmpty);
    });

    test('正在編輯的文字：草稿的字型也換掉（按 ✕ 不會回到已刪的字型）', () async {
      await seed();
      final edit = container.read(textEditControllerProvider.notifier);
      edit.select(0);
      edit.previewLook(data().texts[0].look.copyWith(size: 99));
      expect(container.read(textEditControllerProvider).draft!.font, ttfId);
      await fonts().delete(ttfId);
      final s = container.read(textEditControllerProvider);
      expect(s.draft!.font, defaultTextFont);
      expect(s.draft!.size, 99);
    });

    test('字型清單存不進去：字型留在清單上、顯示完整錯誤、可以再刪一次', () async {
      await seed();
      fontStore.saveError = StateError('save boom');
      final ok = await fonts().delete(ttfId);
      expect(ok, isFalse);
      expect(state().error, contains('save boom'));
      expect(state().fonts.map((f) => f.id), contains(ttfId));
      expect(content.released, isEmpty);
      // 已換掉的部分不指到不存在的字型：換掉是安全的，字型還在清單上也沒事
      fontStore.saveError = null;
      expect(await fonts().delete(ttfId), isTrue);
      expect(state().fonts.map((f) => f.id), [otfId]);
      expect(state().error, isNull);
    });

    test('模板存不進去：字型留在清單上、顯示完整錯誤', () async {
      await seed();
      templates.saveError = StateError('template boom');
      expect(await fonts().delete(ttfId), isFalse);
      expect(state().error, contains('template boom'));
      expect(state().fonts.map((f) => f.id), contains(ttfId));
      expect(fontStore.stored.map((f) => f.id), contains(ttfId));
    });

    test('時間軸存不進去：什麼都不動', () async {
      await seed();
      timelineStore.saveError = StateError('timeline boom');
      expect(await fonts().delete(ttfId), isFalse);
      expect(state().error, contains('timeline boom'));
      expect(state().fonts.map((f) => f.id), contains(ttfId));
      expect(templates.stored.templates.first.look.font, ttfId);
    });

    test('模板存檔壞掉：不擋刪字型（模板本來就讀不出來，要先清空）', () async {
      await seed(brokenTemplates: true);
      expect(container.read(templateControllerProvider).broken, isTrue);
      expect(await fonts().delete(ttfId), isTrue, reason: '${state().error}');
      expect(state().fonts.map((f) => f.id), [otfId]);
    });

    test('放權限失敗：字型已經刪掉，錯誤完整顯示', () async {
      await seed();
      content.releaseError = StateError('release boom');
      expect(await fonts().delete(ttfId), isTrue);
      expect(state().fonts.map((f) => f.id), [otfId]);
      expect(state().error, contains('release boom'));
    });

    test('刪不存在的字型：回傳 false、不動任何東西', () async {
      await seed();
      expect(await fonts().delete('u_beef'), isFalse);
      expect(state().fonts, hasLength(2));
      expect(state().error, contains('u_beef'));
    });
  });
}
