// 文字存檔：錯了會弄丟使用者的東西。
import 'package:app/data/app_database.dart';
import 'package:app/data/timeline_store.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../logic/text_helpers.dart';

const a = Clip(file: '/app/videos/rec_1.mp4', start: 0, end: 600);
const b = Clip(file: 'content://media/7', start: 60, end: 300, speed: 150);

/// 時間軸存在第 1 列、要刪的影片第 2 列、文字第 3 列。
const textRow = 3;

void main() {
  late AppDatabase db;
  late TimelineStore store;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    store = TimelineStore(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<String?> rawRow(int id) async => (await (db.select(
    db.timelines,
  )..where((t) => t.id.equals(id))).getSingleOrNull())?.json;

  Future<void> writeRaw(int id, String json) => db
      .into(db.timelines)
      .insertOnConflictUpdate(
        TimelinesCompanion.insert(id: Value(id), json: json),
      );

  final withTexts = put(const TimelineData(clips: [a, b]), [
    ('一', 100),
    ('二', 150),
    ('三', 650),
  ]);

  test('第 4 列曾存常用色（2026-12-18 拿掉）：留著舊資料或壞資料，時間軸照常讀寫', () async {
    await store.saveData(withTexts);
    await writeRaw(4, '["#FF0000","#00FF00"]');
    expect((await store.loadData())!.texts, withTexts.texts);
    await writeRaw(4, '這不是 JSON {{{');
    expect((await store.loadData())!.texts, withTexts.texts);
    await store.saveData(withTexts);
    expect(await rawRow(4), '這不是 JSON {{{', reason: '不讀也不寫這一列');
  });

  test('片段和文字存了再讀回一樣', () async {
    await store.saveData(withTexts);
    final back = await store.loadData();
    expect(back!.clips, hasLength(2));
    expect(spans(back), spans(withTexts));
    expect(back.texts[indexOf(back, '三')].clip, 1);
  });

  test('從來沒存過：null', () async {
    expect(await store.loadData(), isNull);
  });

  test('舊存檔只有片段、沒有文字那份：片段一個不少，文字是空的', () async {
    await writeRaw(1, encodeTimeline([a, b]));
    final back = await store.loadData();
    expect(back!.clips, hasLength(2));
    expect(back.texts, isEmpty);
    // 舊的讀法照常
    expect(await store.load(), hasLength(2));
  });

  group('文字存檔壞掉', () {
    const bad = '[{"text":"A","clip":0,"from":0,"to":18000,"color":"red"}]';

    test('讀的時候丟出完整錯誤，不當成沒有文字', () async {
      await store.saveData(withTexts);
      await writeRaw(textRow, bad);
      await expectLater(
        store.loadData(),
        throwsA(
          isA<TimelineFormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('第 1 句'), contains('color')),
          ),
        ),
      );
    });

    test('跟片段對不上（沒有那一段）也報錯', () async {
      await store.saveData(withTexts);
      await writeRaw(textRow, '[{"text":"A","clip":5,"from":0,"to":18000}]');
      await expectLater(
        store.loadData(),
        throwsA(isA<TimelineFormatException>()),
      );
    });

    test('改片段、改文字都不會把壞掉的存檔蓋掉', () async {
      await store.saveData(withTexts);
      await writeRaw(textRow, bad);
      final clipsBefore = await rawRow(1);
      await expectLater(
        store.changeData((d) => d.append(a)),
        throwsA(isA<TimelineFormatException>()),
      );
      await expectLater(
        store.change((clips) => [...clips, a]),
        throwsA(isA<TimelineFormatException>()),
      );
      await expectLater(store.append(a), throwsA(anything));
      expect(await rawRow(textRow), bad);
      expect(await rawRow(1), clipsBefore);
    });

    test('清空時間軸（save）：片段和文字都清掉，之後可以再用', () async {
      await store.saveData(withTexts);
      await writeRaw(textRow, bad);
      await store.save(const []);
      final back = await store.loadData();
      expect(back!.clips, isEmpty);
      expect(back.texts, isEmpty);
      await store.changeData((d) => d.append(a).addText(0, text: 'x'));
      expect(spans((await store.loadData())!), ['x 0-180 t0']);
    });
  });

  group('片段和文字在同一個交易存', () {
    /// 讓寫文字那一列一定失敗（模擬磁碟出錯）。
    Future<void> breakTextWrites() async {
      for (final op in ['INSERT', 'UPDATE']) {
        await db.customStatement(
          'CREATE TRIGGER fail_text_$op BEFORE $op ON timelines '
          'WHEN NEW.id = $textRow '
          "BEGIN SELECT RAISE(ABORT, '模擬寫文字失敗'); END;",
        );
      }
    }

    test('saveData 寫文字失敗：片段也不變', () async {
      await store.saveData(const TimelineData(clips: [a]));
      await breakTextWrites();
      await expectLater(store.saveData(withTexts), throwsA(anything));
      final back = await store.loadData();
      expect(back!.clips, hasLength(1));
      expect(back.texts, isEmpty);
    });

    test('changeData 寫文字失敗：片段也不變，要刪的影片紀錄也不變', () async {
      await store.saveData(withTexts);
      await breakTextWrites();
      await expectLater(
        store.changeData((d) => d.removeClip(0, a)),
        throwsA(anything),
      );
      final back = await store.loadData();
      expect(back!.clips, hasLength(2));
      expect(spans(back), spans(withTexts));
      expect(await store.pendingDeletes(), isEmpty);
    });
  });

  test('changeData 刪掉的影片照樣記到「下次開 app 要刪」', () async {
    await store.saveData(withTexts);
    final after = await store.changeData((d) => d.removeClip(0, a));
    expect(after.clips, hasLength(1));
    // 三 原本 650-760（截到片尾），B 從 0 開始後在 50-160
    expect(spans(after), ['三 50-160 t0']);
    expect(await store.pendingDeletes(), {a.file});
  });

  test('只改片段的舊方法（change）：文字跟著新片段對不上就丟錯，不存', () async {
    await store.saveData(withTexts);
    await expectLater(
      store.change((clips) => [clips[1]]),
      throwsA(isA<TimelineFormatException>()),
    );
    expect(spans((await store.loadData())!), spans(withTexts));
  });
}
