import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:app/media/video_keeper.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/trim_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_trim.dart';
import 'fake_video_picker.dart';

const pathA = '/data/a.mp4';
const pathB = '/data/b.mp4';

/// probeJson 預設 14.400 秒 = 864 格。
const length = 864;

late FakeTimelineStore store;
late FakeVideoKeeper keeper;
late FakeVideoPicker picker;
late String Function() probe;

ProviderContainer make() {
  final c = ProviderContainer.test(
    overrides: [
      videoPickerProvider.overrideWithValue(picker),
      mediaRunnerProvider.overrideWithValue(
        FakeMediaRunner(
          onFfmpeg: (a, c) async => throw StateError('不該執行 FFmpeg'),
          onProbe: (args) => okResult(args, probe()),
        ),
      ),
      ...trimOverrides(store: store, keeper: keeper),
    ],
  );
  // 跟畫面一樣一直看著，剪點控制器才會存在
  c.listen(trimControllerProvider, (_, _) {});
  return c;
}

ImportState imported(ProviderContainer c) => c.read(importControllerProvider);
TrimState trim(ProviderContainer c) => c.read(trimControllerProvider);
TrimReady ready(ProviderContainer c) => trim(c) as TrimReady;
TrimController trimmer(ProviderContainer c) =>
    c.read(trimControllerProvider.notifier);

Future<void> pick(ProviderContainer c, [String? path]) async {
  if (path != null) picker.respond = () async => path;
  await c.read(importControllerProvider.notifier).pick();
  await pumpEventQueue();
}

Future<void> restore(ProviderContainer c) async {
  await c.read(importControllerProvider.notifier).restore();
  await pumpEventQueue();
}

Duration seconds(int s) => Duration(seconds: s);

void expectFailed(ProviderContainer c, List<String> keywords) {
  expect(
    imported(c),
    isA<ImportFailed>().having(
      (s) => s.message,
      'message',
      allOf([for (final k in keywords) contains(k)]),
    ),
  );
}

void main() {
  setUp(() {
    store = FakeTimelineStore();
    keeper = FakeVideoKeeper();
    picker = FakeVideoPicker(() async => pathA);
    probe = probeJson;
  });

  group('選新影片', () {
    test('剪點預設整支，馬上存檔', () async {
      final c = make();
      expect(trim(c), isA<TrimNone>());

      await pick(c);

      expect((ready(c).clip.start, ready(c).clip.end), (0, length));
      expect(ready(c).path, pathA);
      expect(store.saved, ['$pathA 0-$length']);
    });

    test('收檔後用新位置當路徑、存的也是新位置', () async {
      keeper.rename = (_) => '/files/videos/1.mp4';
      final c = make();

      await pick(c);

      expect((imported(c) as ImportLoaded).path, '/files/videos/1.mp4');
      expect(store.saved, ['/files/videos/1.mp4 0-$length']);
    });

    test('收檔失敗 → 完整錯誤，不存', () async {
      keeper.keepError = const VideoKeepException('搬不動 xyz');
      final c = make();

      await pick(c);

      expectFailed(c, ['搬不動 xyz']);
      expect(store.saved, isEmpty);
      expect(trim(c), isA<TrimNone>());
    });

    test('長度不到 1 格 → 「影片太短」，不收檔、不存', () async {
      probe = () => probeJson(duration: '0.010000');
      final c = make();

      await pick(c);

      expectFailed(c, ['影片太短', pathA]);
      expect(keeper.kept, isEmpty);
      expect(store.saved, isEmpty);
    });

    test('剛好 1 格 → 開頭 0 結尾 1', () async {
      probe = () => probeJson(duration: '0.016667');
      final c = make();

      await pick(c);

      expect((ready(c).clip.start, ready(c).clip.end), (0, 1));
    });

    test('按取消 → 剪點不變、不再存', () async {
      final c = make();
      await pick(c);
      await trimmer(c).setStart(seconds(2));
      picker.respond = () async => null;

      await pick(c);

      expect(ready(c).clip.start, 120);
      expect(store.saved.length, 2);
    });

    test('剪點控制器晚一點才建立，也接得上目前的影片', () async {
      final c = ProviderContainer.test(
        overrides: [
          videoPickerProvider.overrideWithValue(picker),
          mediaRunnerProvider.overrideWithValue(
            FakeMediaRunner(
              onFfmpeg: (a, c) async => throw StateError('不該執行'),
              onProbe: (args) => okResult(args, probeJson()),
            ),
          ),
          ...trimOverrides(store: store, keeper: keeper),
        ],
      );
      await c.read(importControllerProvider.notifier).pick();
      c.listen(trimControllerProvider, (_, _) {});
      await pumpEventQueue();

      expect(ready(c).path, pathA);
      expect(store.saved.length, 1);
    });
  });

  group('設剪點', () {
    test('每次改都存', () async {
      final c = make();
      await pick(c);

      await trimmer(c).setStart(seconds(2));
      await trimmer(c).setEnd(seconds(10));

      expect((ready(c).clip.start, ready(c).clip.end), (120, 600));
      expect(store.saved, [
        '$pathA 0-$length',
        '$pathA 120-$length',
        '$pathA 120-600',
      ]);
    });

    test('開頭 ≥ 結尾 → 顯示原因，剪點不變、不存；下一次成功就清掉訊息', () async {
      final c = make();
      await pick(c);
      await trimmer(c).setEnd(seconds(5));

      await trimmer(c).setStart(seconds(6));

      expect(ready(c).message, contains('開頭要在結尾之前'));
      expect((ready(c).clip.start, ready(c).clip.end), (0, 300));
      expect(store.saved.length, 2);

      await trimmer(c).setStart(seconds(1));
      expect(ready(c).message, isNull);
    });

    test('超過影片結尾 → 對齊並寫「已對齊影片結尾」', () async {
      final c = make();
      await pick(c);

      await trimmer(c).setEnd(seconds(15));

      expect(ready(c).clip.end, length);
      expect(ready(c).message, contains('已對齊影片結尾'));
    });

    test('還沒有影片時按 → 什麼都不做', () async {
      final c = make();
      await trimmer(c).setStart(seconds(1));
      await trimmer(c).setEnd(seconds(1));
      expect(trim(c), isA<TrimNone>());
      expect(store.saved, isEmpty);
    });
  });

  group('存檔失敗與順序', () {
    test('存不進去 → 完整錯誤＋「還沒存」，剪點留著；下次改再存成功就清掉', () async {
      final c = make();
      await pick(c);
      store.saveError = StateError('磁碟滿了');

      await trimmer(c).setStart(seconds(2));

      expect(ready(c).clip.start, 120);
      expect(ready(c).saveError, allOf(contains('還沒存'), contains('磁碟滿了')));

      store.saveError = null;
      await trimmer(c).setStart(seconds(3));
      expect(ready(c).saveError, isNull);
      expect(store.stored!.single.start, 180);
    });

    test('資料庫一開始就打不開 → 畫面照樣顯示完整錯誤', () async {
      final c = ProviderContainer.test(
        overrides: [
          videoPickerProvider.overrideWithValue(picker),
          mediaRunnerProvider.overrideWithValue(
            FakeMediaRunner(
              onFfmpeg: (a, c) async => throw StateError('不該執行'),
              onProbe: (args) => okResult(args, probeJson()),
            ),
          ),
          videoKeeperProvider.overrideWithValue(keeper),
          timelineStoreProvider.overrideWith(
            (ref) => throw StateError('開不了資料庫'),
          ),
        ],
        retry: (_, _) => null,
      );
      c.listen(trimControllerProvider, (_, _) {});

      await c.read(importControllerProvider.notifier).pick();
      await pumpEventQueue();

      expect(ready(c).saveError, allOf(contains('還沒存'), contains('開不了資料庫')));
    });

    test('改很快：第一次存很慢，最後存進去的仍是最新的', () async {
      final c = make();
      await pick(c);
      final gate = store.saveGate = Completer<void>();

      final first = trimmer(c).setStart(seconds(1));
      final second = trimmer(c).setStart(seconds(2));
      await pumpEventQueue();
      expect(store.saved.length, 1); // 第二次排隊中，沒有插隊

      gate.complete();
      await Future.wait([first, second]);

      expect(store.stored!.single.start, 120);
    });

    test('舊的那次失敗、新的成功 → 不顯示舊錯誤', () async {
      final c = make();
      await pick(c);
      final gate = store.saveGate = Completer<void>();
      store.saveError = StateError('第一次壞掉');
      final first = trimmer(c).setStart(seconds(1));
      await pumpEventQueue();
      store.saveError = null;
      final second = trimmer(c).setStart(seconds(2));

      gate.complete();
      await Future.wait([first, second]);

      expect(ready(c).saveError, isNull);
    });

    test('改完馬上換影片：舊影片的存檔失敗不會出現在新影片上', () async {
      final c = make();
      await pick(c);
      final gate = store.saveGate = Completer<void>();
      store.saveError = StateError('A 壞掉');
      final first = trimmer(c).setStart(seconds(1));
      await pumpEventQueue();
      store.saveError = null;
      final second = pick(c, pathB);

      gate.complete();
      await Future.wait([first, second]);
      await pumpEventQueue();

      expect(ready(c).path, pathB);
      expect(ready(c).saveError, isNull);
      expect(store.stored!.single.file, pathB);
    });
  });

  group('換影片時放掉舊的', () {
    test('新的存好才放掉舊的', () async {
      final c = make();
      await pick(c);
      final gate = store.saveGate = Completer<void>();

      await pick(c, pathB);
      expect(keeper.released, isEmpty);

      gate.complete();
      await pumpEventQueue();
      expect(keeper.released, [pathA]);
    });

    test('新的存不進去 → 舊的不放掉（資料庫還指著它）', () async {
      final c = make();
      await pick(c);
      store.saveError = StateError('x');

      await pick(c, pathB);

      expect(keeper.released, isEmpty);

      // 之後改剪點存成功，才放掉 A
      store.saveError = null;
      await trimmer(c).setStart(seconds(1));
      expect(keeper.released, [pathA]);
    });

    test('A → B → 馬上又選回 A（B 還沒存完）→ 不放掉正在用的 A', () async {
      final c = make();
      await pick(c);
      final gate = store.saveGate = Completer<void>();
      await pick(c, pathB);
      await pick(c, pathA);

      gate.complete();
      await pumpEventQueue();

      expect(keeper.released, [pathB]);
      expect(store.stored!.single.file, pathA);
    });

    test('同一支影片改剪點 → 不放掉', () async {
      final c = make();
      await pick(c);
      await trimmer(c).setStart(seconds(1));
      expect(keeper.released, isEmpty);
    });

    test('放不掉 → 顯示完整訊息', () async {
      keeper.releaseProblem = '刪不掉舊影片 A';
      final c = make();
      await pick(c);

      await pick(c, pathB);

      expect(ready(c).warning, contains('刪不掉舊影片 A'));
    });

    test('開 app 讀回後換影片 → 讀回的那支也會放掉', () async {
      store.stored = [const Clip(file: pathA, start: 0, end: 60)];
      final c = make();
      await restore(c);

      await pick(c, pathB);

      expect(keeper.released, [pathA]);
    });
  });

  group('開 app 讀回', () {
    test('沒存過 → 空畫面', () async {
      final c = make();
      await restore(c);
      expect(imported(c), isA<ImportIdle>());
    });

    test('空陣列 → 當作沒影片', () async {
      store.stored = [];
      final c = make();
      await restore(c);
      expect(imported(c), isA<ImportIdle>());
    });

    test('存了 1 段 → 讀回剪點，不重新收檔、不重存', () async {
      store.stored = [const Clip(file: pathA, start: 120, end: 600)];
      final c = make();

      await restore(c);

      expect((imported(c) as ImportLoaded).path, pathA);
      expect((ready(c).clip.start, ready(c).clip.end), (120, 600));
      expect(keeper.kept, isEmpty);
      expect(store.saved, isEmpty);
    });

    test('讀回期間是「讀取中」，這時按選影片會被忽略', () async {
      store.stored = [const Clip(file: pathA, start: 0, end: 60)];
      final c = make();

      final done = c.read(importControllerProvider.notifier).restore();
      expect(imported(c), isA<ImportLoading>());
      await c.read(importControllerProvider.notifier).pick();
      await done;

      expect(picker.calls, 0);
      expect(imported(c), isA<ImportLoaded>());
    });

    test('已經選了影片就不讀回', () async {
      store.stored = [const Clip(file: pathB, start: 0, end: 60)];
      final c = make();
      await pick(c);
      store.stored = [const Clip(file: pathB, start: 0, end: 60)];

      await restore(c);

      expect((imported(c) as ImportLoaded).path, pathA);
    });

    test('影片檔不見／ffprobe 失敗 → 完整錯誤，講清楚重選會覆蓋', () async {
      store.stored = [const Clip(file: pathA, start: 0, end: 60)];
      probe = () => 'not json';
      final c = make();

      await restore(c);

      expectFailed(c, [pathA, 'not json', '重新選影片', '覆蓋']);
      expect(store.saved, isEmpty);
    });

    test('剪點超過影片（手改資料庫）→ 完整錯誤，不偷偷修', () async {
      store.stored = [const Clip(file: pathA, start: 0, end: 9999)];
      final c = make();

      await restore(c);

      expectFailed(c, ['9999', '$length', '覆蓋']);
      expect(store.stored!.single.end, 9999);
    });

    test('路徑是空白 → 錯誤', () async {
      store.stored = [const Clip(file: ' ', start: 0, end: 60)];
      final c = make();
      await restore(c);
      expectFailed(c, ['路徑是空的', '覆蓋']);
    });

    test('2 段 → 錯誤，不偷偷只拿第一段', () async {
      store.stored = [
        const Clip(file: pathA, start: 0, end: 60),
        const Clip(file: pathB, start: 0, end: 60),
      ];
      final c = make();

      await restore(c);

      expectFailed(c, ['目前只支援 1 段', '2 段']);
    });

    test('JSON 壞掉 → 完整錯誤', () async {
      store.loadError = const TimelineFormatException('第 1 段怪怪的');
      final c = make();
      await restore(c);
      expectFailed(c, ['第 1 段怪怪的', '覆蓋']);
    });

    test('資料庫開不了 → 完整錯誤', () async {
      store.loadError = StateError('database locked');
      final c = make();
      await restore(c);
      expectFailed(c, ['database locked']);
    });

    test('讀回失敗後重選 → 覆蓋舊資料', () async {
      store.loadError = const TimelineFormatException('壞');
      final c = make();
      await restore(c);

      await pick(c);

      expect(store.stored!.single.file, pathA);
    });
  });

  group('開 app 列出沒用到的影片', () {
    List<String> notes(ProviderContainer c) => c.read(startupNotesProvider);

    test('有殘留 → 列出來，並告訴收檔器哪支在用', () async {
      store.stored = [const Clip(file: pathA, start: 0, end: 60)];
      keeper.leftoverFiles = ['/files/videos/old.mp4'];
      final c = make();

      await restore(c);

      expect(keeper.askedInUse, pathA);
      expect(notes(c).single, contains('/files/videos/old.mp4'));
      expect(keeper.released, isEmpty);
    });

    test('沒有殘留 → 不顯示', () async {
      final c = make();
      await restore(c);
      expect(notes(c), isEmpty);
    });

    test('列不出來 → 顯示錯誤，剪點照樣讀回', () async {
      store.stored = [const Clip(file: pathA, start: 0, end: 60)];
      keeper.leftoverError = StateError('權限不足');
      final c = make();

      await restore(c);

      expect(notes(c).single, contains('權限不足'));
      expect(imported(c), isA<ImportLoaded>());
    });

    test('資料庫讀不出來 → 不知道哪支在用，不列', () async {
      store.loadError = StateError('x');
      keeper.leftoverFiles = ['/files/videos/old.mp4'];
      final c = make();
      await restore(c);
      expect(notes(c), isEmpty);
    });
  });

  test('畫面關掉後存檔才回來 → 不丟例外', () async {
    final c = make();
    await pick(c);
    final gate = store.saveGate = Completer<void>();
    final done = trimmer(c).setStart(seconds(1));
    await pumpEventQueue();

    c.dispose();
    gate.complete();
    await done;

    expect(store.stored!.single.start, 60); // 資料照樣寫完
  });
}
