import 'dart:io';

import 'package:app/data/app_database.dart';
import 'package:app/data/timeline_store.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const clipA = Clip(file: '/sdcard/Movies/a.mp4', start: 0, end: 120);
const clipB = Clip(file: '/sdcard/Movies/b.mp4', start: 60, end: 300);

void expectSame(List<Clip>? actual, List<Clip> expected) {
  expect(actual, isNotNull);
  expect(actual!.length, expected.length);
  for (var i = 0; i < expected.length; i++) {
    expect(actual[i].file, expected[i].file);
    expect(actual[i].start, expected[i].start);
    expect(actual[i].end, expected[i].end);
  }
}

void main() {
  group('用記憶體資料庫', () {
    late AppDatabase db;
    late TimelineStore store;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      store = TimelineStore(db);
    });

    tearDown(() async {
      await db.close();
    });

    group('下次開 app 要刪的影片', () {
      const rec = Clip(file: '/app/videos/rec_1.mp4', start: 0, end: 60);
      const half = Clip(file: '/app/videos/rec_1.mp4', start: 30, end: 60);
      const gallery = Clip(file: 'content://media/7', start: 0, end: 60);

      test('改掉後時間軸完全不用的檔案才記；相簿位置不記', () async {
        await store.save([rec, half, gallery]);
        await store.change((_) => [half, gallery]);
        expect(await store.pendingDeletes(), isEmpty);
        await store.change((_) => []);
        expect(await store.pendingDeletes(), {rec.file});
      });

      test('又放回時間軸（復原）就拿掉', () async {
        await store.save([rec]);
        await store.change((_) => []);
        await store.change((_) => [rec]);
        expect(await store.pendingDeletes(), isEmpty);
      });

      test('清空（save）不記', () async {
        await store.save([rec]);
        await store.save([]);
        expect(await store.pendingDeletes(), isEmpty);
      });

      test('紀錄讀不懂：丟錯，時間軸不變；重設後可以再改', () async {
        await store.save([rec]);
        await db
            .into(db.timelines)
            .insert(TimelinesCompanion.insert(id: const Value(2), json: '壞掉'));
        await expectLater(store.pendingDeletes(), throwsA(anything));
        await expectLater(store.change((_) => []), throwsA(anything));
        expectSame(await store.load(), [rec]);
        await store.setPendingDeletes({});
        await store.change((_) => []);
        expect(await store.pendingDeletes(), {rec.file});
      });
    });

    test('appendAll：一次加好幾段，照順序接在原有的後面（案例 78）', () async {
      await store.save([clipA]);
      final result = await store.appendAll([clipB, clipA]);
      expectSame(result, [clipA, clipB, clipA]);
      expectSame(await store.load(), [clipA, clipB, clipA]);
    });

    test('appendAll：舊資料讀不懂時丟錯、什麼都不加、不蓋掉（案例 97）', () async {
      await db
          .into(db.timelines)
          .insert(TimelinesCompanion.insert(id: const Value(1), json: '壞掉'));
      await expectLater(store.appendAll([clipA, clipB]), throwsA(anything));
      expect((await db.select(db.timelines).getSingle()).json, '壞掉');
    });

    test('存一份時間軸再讀出來，內容一樣', () async {
      await store.save([clipA, clipB]);
      expectSame(await store.load(), [clipA, clipB]);
    });

    test('從來沒存過時，讀出來是 null（不是空的時間軸）', () async {
      expect(await store.load(), isNull);
    });

    test('存兩次，第二次覆蓋第一次', () async {
      await store.save([clipA, clipB]);
      await store.save([clipB]);
      expectSame(await store.load(), [clipB]);
    });

    test('存空時間軸，讀出來是空的時間軸（跟沒存過不同）', () async {
      await store.save([clipA]);
      await store.save([]);
      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded, isEmpty);
    });

    test('檔名有中文、空格、引號、換行時，存讀後不變', () async {
      const weird = Clip(
        file: "/sdcard/Movies/我的 影片 'x' \"y\"\n(1).mp4",
        start: 3,
        end: 9,
      );
      await store.save([weird]);
      expectSame(await store.load(), [weird]);
    });

    test('存檔中途失敗時，丟出錯誤，舊資料還在', () async {
      await store.save([clipA]);

      // 讓資料庫在寫入時一定失敗，模擬存到一半出事。
      await db.customStatement('''
        CREATE TRIGGER fail_insert BEFORE INSERT ON timelines
        BEGIN SELECT RAISE(ABORT, '故意失敗：寫入'); END
      ''');
      await db.customStatement('''
        CREATE TRIGGER fail_update BEFORE UPDATE ON timelines
        BEGIN SELECT RAISE(ABORT, '故意失敗：更新'); END
      ''');

      await expectLater(store.save([clipB]), throwsA(anything));

      await db.customStatement('DROP TRIGGER fail_insert');
      await db.customStatement('DROP TRIGGER fail_update');
      expectSame(await store.load(), [clipA]);
    });

    test('資料庫裡的 JSON 被改壞，讀取時丟完整錯誤，不回傳空時間軸', () async {
      await store.save([clipA]);
      await db.customStatement("UPDATE timelines SET json = '[{\"file\":'");
      await expectLater(
        store.load(),
        throwsA(
          isA<TimelineFormatException>().having(
            (e) => e.message,
            'message',
            contains('不是正確的 JSON'),
          ),
        ),
      );
    });

    test('資料庫裡的 JSON 是物件不是陣列，讀取時丟錯', () async {
      await store.save([clipA]);
      await db.customStatement("UPDATE timelines SET json = '{\"a\":1}'");
      await expectLater(
        store.load(),
        throwsA(
          isA<TimelineFormatException>().having(
            (e) => e.message,
            'message',
            contains('應該是陣列'),
          ),
        ),
      );
    });

    test('時間軸存成空的之後加一段：變成只有這一段', () async {
      await store.save([]);
      expectSame(await store.append(clipB), [clipB]);
    });

    test('從來沒存過時加一段：變成只有這一段', () async {
      expectSame(await store.append(clipA), [clipA]);
      expectSame(await store.load(), [clipA]);
    });

    test('第 1 步存的 1 段舊資料，加一段後兩段都在', () async {
      // 第 1 步實際寫進資料庫的樣子
      await db.customStatement('''INSERT INTO timelines (id, json) VALUES
        (1, '[{"file":"/sdcard/Movies/a.mp4","start":0,"end":120}]')''');
      await store.append(clipB);
      expectSame(await store.load(), [clipA, clipB]);
    });

    test('同時加很多段（沒有互相等）：一段都不能少', () async {
      await Future.wait([for (var i = 0; i < 20; i++) store.append(clipA)]);
      expect(await store.load(), hasLength(20));
    });

    test('舊資料壞掉時加一段：丟錯，壞資料原樣保留、不覆蓋', () async {
      await store.save([clipA]);
      await db.customStatement("UPDATE timelines SET json = '[{'");
      await expectLater(
        store.append(clipB),
        throwsA(isA<TimelineFormatException>()),
      );
      final row = await db.select(db.timelines).getSingle();
      expect(row.json, '[{');
    });

    test('加一段寫到一半失敗：丟錯，舊的時間軸不變', () async {
      await store.save([clipA]);
      await db.customStatement('''
        CREATE TRIGGER fail_insert BEFORE INSERT ON timelines
        BEGIN SELECT RAISE(ABORT, '故意失敗'); END
      ''');
      await db.customStatement('''
        CREATE TRIGGER fail_update BEFORE UPDATE ON timelines
        BEGIN SELECT RAISE(ABORT, '故意失敗'); END
      ''');
      await expectLater(store.append(clipB), throwsA(anything));
      expectSame(await store.load(), [clipA]);
    });

    test('改其中一段的剪點，其他段不變', () async {
      await store.save([clipA, clipB]);
      const trimmed = Clip(file: '/sdcard/Movies/b.mp4', start: 90, end: 200);
      expectSame(await store.replaceAt(1, trimmed), [clipA, trimmed]);
      expectSame(await store.load(), [clipA, trimmed]);
    });

    test('改不存在的段、別支影片、從來沒存過：丟錯，資料不變', () async {
      await expectLater(
        store.replaceAt(0, clipA),
        throwsA(isA<ClipException>()),
      );
      expect(await store.load(), isNull);
      await store.save([clipA]);
      for (final index in [-1, 1]) {
        await expectLater(
          store.replaceAt(index, clipA),
          throwsA(isA<ClipException>()),
        );
      }
      await expectLater(
        store.replaceAt(0, clipB),
        throwsA(isA<ClipException>()),
      );
      expectSame(await store.load(), [clipA]);
    });

    test('改剪點的同時又加一段：兩個結果都在', () async {
      await store.save([clipA]);
      const trimmed = Clip(file: '/sdcard/Movies/a.mp4', start: 5, end: 50);
      await Future.wait([store.replaceAt(0, trimmed), store.append(clipB)]);
      expectSame(await store.load(), [trimmed, clipB]);
    });

    test('資料庫裡的欄位型別不對，讀取時丟錯並指出第幾段', () async {
      await store.save([clipA]);
      await db.customStatement(
        '''UPDATE timelines SET json = '[{"file":"a.mp4","start":"0","end":5}]' ''',
      );
      await expectLater(
        store.load(),
        throwsA(
          isA<TimelineFormatException>().having(
            (e) => e.message,
            'message',
            contains('第 1 段'),
          ),
        ),
      );
    });
  });

  group('用實際的檔案', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('cutlog_db_test_');
    });

    tearDown(() {
      dir.deleteSync(recursive: true);
    });

    test('存好、關閉、重新打開，剪點還在', () async {
      final file = File('${dir.path}/cutlog.sqlite');

      final first = AppDatabase(NativeDatabase(file));
      await TimelineStore(first).save([clipA, clipB]);
      await first.close();

      final second = AppDatabase(NativeDatabase(file));
      addTearDown(second.close);
      expectSame(await TimelineStore(second).load(), [clipA, clipB]);
    });

    test('加一段、關閉、重新打開，所有段都還在', () async {
      final file = File('${dir.path}/cutlog.sqlite');

      final first = AppDatabase(NativeDatabase(file));
      await TimelineStore(first).append(clipA);
      await TimelineStore(first).append(clipB);
      await first.close();

      final second = AppDatabase(NativeDatabase(file));
      addTearDown(second.close);
      expectSame(await TimelineStore(second).load(), [clipA, clipB]);
    });
  });
}
