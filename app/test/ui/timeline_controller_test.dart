import 'dart:async';

import 'package:app/data/app_database.dart';
import 'package:app/data/timeline_store.dart';
import 'package:app/logic/clip.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_trim.dart';

const clipA = Clip(file: '/videos/video_1.mp4', start: 0, end: 862);
const clipB = Clip(file: '/videos/rec_2.mp4', start: 12, end: 301);
const clipC = Clip(file: '/videos/rec_3.mp4', start: 0, end: 10);

List<String> describe(List<Clip>? clips) => [
  for (final c in clips ?? const <Clip>[]) '${c.file} ${c.start}-${c.end}',
];

void main() {
  group('用記憶體資料庫（真的交易）', () {
    late AppDatabase db;
    late TimelineStore store;
    late ProviderContainer container;

    TimelineState state() => container.read(timelineControllerProvider);
    TimelineController controller() =>
        container.read(timelineControllerProvider.notifier);

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      store = TimelineStore(db);
      container = ProviderContainer.test(
        overrides: [
          timelineStoreProvider.overrideWithValue(store),
          fontStoreProvider.overrideWithValue(FakeFontStore()),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    test('還沒讀：沒有片段、還沒讀完、沒有錯誤', () {
      expect(state().loaded, isFalse);
      expect(state().clips, isEmpty);
      expect(state().error, isNull);
    });

    test('從來沒存過：讀完是 0 段，沒有錯誤', () async {
      await controller().load();
      expect(state().loaded, isTrue);
      expect(state().clips, isEmpty);
      expect(state().error, isNull);
    });

    test('第 1 步存的 1 段照樣讀得出來', () async {
      await store.save([clipA]);
      await controller().load();
      expect(describe(state().clips), describe([clipA]));
    });

    test('20 段照順序讀出來', () async {
      final clips = [
        for (var i = 0; i < 20; i++)
          Clip(file: '/videos/rec_$i.mp4', start: i, end: i + 10),
      ];
      await store.save(clips);
      await controller().load();
      expect(describe(state().clips), describe(clips));
    });

    test('存的內容讀不懂：顯示完整錯誤，不當成 0 段，也不覆蓋', () async {
      await db
          .into(db.timelines)
          .insert(
            TimelinesCompanion.insert(id: const Value(1), json: '不是 JSON'),
          );
      await controller().load();
      expect(state().loaded, isTrue);
      expect(state().error, contains('讀不懂'));
      expect(state().clips, isEmpty);

      // 之後加一段也不能把壞資料蓋掉
      await expectLater(controller().append(clipB), throwsA(anything));
      final row = await db.select(db.timelines).getSingle();
      expect(row.json, '不是 JSON');
    });

    test('加一段：畫面上的清單跟資料庫都多一段', () async {
      await store.save([clipA]);
      await controller().load();
      final result = await controller().append(clipB);
      expect(describe(result), describe([clipA, clipB]));
      expect(describe(state().clips), describe([clipA, clipB]));
      expect(describe(await store.load()), describe([clipA, clipB]));
    });

    test('還沒讀就加一段：照樣加在資料庫原有的後面', () async {
      await store.save([clipA]);
      await controller().append(clipB);
      expect(describe(state().clips), describe([clipA, clipB]));
    });

    test('同時加 20 段：一段不少，畫面跟資料庫一致', () async {
      await controller().load();
      final added = [
        for (var i = 0; i < 20; i++)
          Clip(file: '/videos/rec_$i.mp4', start: 0, end: 10 + i),
      ];
      await Future.wait([for (final c in added) controller().append(c)]);
      final saved = await store.load();
      expect(saved, hasLength(20));
      expect(describe(state().clips), describe(saved));
      expect(describe(saved).toSet(), describe(added).toSet());
    });

    test('讀取還沒做完就加一段：最後畫面上有新加的那段', () async {
      await store.save([clipA]);
      final loading = controller().load();
      final appending = controller().append(clipB);
      await Future.wait([loading, appending]);
      expect(describe(state().clips), describe([clipA, clipB]));
    });

    test('改第 2 段剪點：只改那段，其他段不變', () async {
      await store.save([clipA, clipB, clipC]);
      await controller().load();
      const changed = Clip(file: '/videos/rec_2.mp4', start: 30, end: 200);
      await controller().replaceAt(1, changed);
      expect(describe(state().clips), describe([clipA, changed, clipC]));
      expect(describe(await store.load()), describe([clipA, changed, clipC]));
    });

    test('改剪點時那段已經是別支影片：丟錯，畫面和資料庫都不變', () async {
      await store.save([clipA, clipB]);
      await controller().load();
      const wrong = Clip(file: '/videos/other.mp4', start: 0, end: 10);
      await expectLater(
        controller().replaceAt(1, wrong),
        throwsA(isA<ClipException>()),
      );
      expect(describe(state().clips), describe([clipA, clipB]));
      expect(describe(await store.load()), describe([clipA, clipB]));
    });

    test('改剪點時沒有那一段：丟錯，畫面不變', () async {
      await store.save([clipA]);
      await controller().load();
      await expectLater(
        controller().replaceAt(5, clipA),
        throwsA(isA<ClipException>()),
      );
      expect(describe(state().clips), describe([clipA]));
    });

    test('同時加一段又改另一段剪點：兩個都有效', () async {
      await store.save([clipA, clipB]);
      await controller().load();
      const changed = Clip(file: '/videos/video_1.mp4', start: 100, end: 500);
      await Future.wait([
        controller().append(clipC),
        controller().replaceAt(0, changed),
      ]);
      expect(describe(state().clips), describe([changed, clipB, clipC]));
      expect(describe(await store.load()), describe([changed, clipB, clipC]));
    });
  });

  group('用假的儲存（失敗情況）', () {
    late FakeTimelineStore store;
    late ProviderContainer container;

    TimelineState state() => container.read(timelineControllerProvider);
    TimelineController controller() =>
        container.read(timelineControllerProvider.notifier);

    setUp(() {
      store = FakeTimelineStore();
      container = ProviderContainer.test(
        overrides: [
          timelineStoreProvider.overrideWithValue(store),
          fontStoreProvider.overrideWithValue(FakeFontStore()),
        ],
      );
    });

    test('資料庫讀取失敗：顯示完整錯誤（含原本的訊息）', () async {
      store.loadError = StateError('磁碟壞了');
      await controller().load();
      expect(state().loaded, isTrue);
      expect(state().error, contains('磁碟壞了'));
      expect(state().clips, isEmpty);
    });

    test('加一段寫入失敗：丟出原本的錯誤，畫面上的清單不變', () async {
      store.stored = [clipA];
      await controller().load();
      store.saveError = StateError('空間不夠');
      await expectLater(controller().append(clipB), throwsA(isA<StateError>()));
      expect(describe(state().clips), describe([clipA]));
    });

    test('改剪點寫入失敗：丟出原本的錯誤，畫面上的清單不變', () async {
      store.stored = [clipA];
      await controller().load();
      store.saveError = StateError('空間不夠');
      const changed = Clip(file: '/videos/video_1.mp4', start: 5, end: 100);
      await expectLater(
        controller().replaceAt(0, changed),
        throwsA(isA<StateError>()),
      );
      expect(describe(state().clips), describe([clipA]));
    });

    test('讀取失敗後再讀一次成功：錯誤消失', () async {
      store.loadError = StateError('暫時失敗');
      await controller().load();
      store.loadError = null;
      store.stored = [clipA];
      await controller().load();
      expect(state().error, isNull);
      expect(describe(state().clips), describe([clipA]));
    });

    test('加一段成功後，之前的讀取錯誤消失', () async {
      store.loadError = StateError('暫時失敗');
      await controller().load();
      store.loadError = null;
      store.stored = [clipA];
      await controller().append(clipB);
      expect(state().error, isNull);
      expect(describe(state().clips), describe([clipA, clipB]));
    });

    test('存檔還沒做完畫面就關了：不會當掉', () async {
      await controller().load();
      final gate = Completer<void>();
      store.saveGate = gate;
      final appending = controller().append(clipB);
      container.dispose();
      gate.complete();
      // 資料庫照樣寫進去；畫面已經關了，結果丟掉就好
      await appending.catchError((_) => <Clip>[]);
      expect(describe(store.stored), describe([clipB]));
    });
  });
}
