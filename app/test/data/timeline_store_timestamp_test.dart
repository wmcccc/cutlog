// 時間戳設定存檔（第 6 列）：錯了會弄丟使用者調好的設定。
import 'package:app/data/app_database.dart';
import 'package:app/data/timeline_store.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:app/logic/timestamp.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const a = Clip(file: '/app/videos/rec_1.mp4', start: 0, end: 600);
const stampRow = 6;
const templateRow = 5;

const custom = TimestampSettings(
  enabled: false,
  look: TextLook(x: 0.2, y: 0.1, size: 80, color: 0xFF0000),
);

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

  const data = TimelineData(clips: [a], timestamp: custom);

  test('設定存了再讀回一樣', () async {
    await store.saveData(data);
    expect((await store.loadData())!.timestamp, custom);
  });

  test('預設值不留那一列；舊存檔（沒有第 6 列）打開是預設值，片段不少', () async {
    await store.saveData(const TimelineData(clips: [a]));
    expect(await rawRow(stampRow), isNull);
    final back = await store.loadData();
    expect(back!.clips, hasLength(1));
    expect(back.timestamp, const TimestampSettings());
  });

  test('改回預設：第 6 列刪掉', () async {
    await store.saveData(data);
    expect(await rawRow(stampRow), isNotNull);
    await store.saveData(data.withTimestamp(const TimestampSettings()));
    expect(await rawRow(stampRow), isNull);
  });

  test('從來沒存過：null（不是預設的空時間軸）', () async {
    expect(await store.loadData(), isNull);
  });

  test('第 6 列只寫一部分欄位：其他用預設', () async {
    await store.saveData(const TimelineData(clips: [a]));
    await writeRaw(stampRow, '{"enabled":false}');
    final back = (await store.loadData())!.timestamp;
    expect(back.enabled, isFalse);
    expect(back.look, defaultTimestampLook);
  });

  test('changeData：片段、文字、設定一起改，一起存', () async {
    await store.saveData(const TimelineData(clips: [a]));
    await store.changeData(
      (d) => d.addText(0, text: '字').withTimestamp(custom),
    );
    final back = (await store.loadData())!;
    expect(back.texts.single.text, '字');
    expect(back.timestamp, custom);
  });

  test('只改片段（append／change）：設定原樣帶著', () async {
    await store.saveData(data);
    await store.append(a);
    expect((await store.loadData())!.timestamp, custom);
    await store.change((clips) => clips.sublist(0, 1));
    expect((await store.loadData())!.timestamp, custom);
  });

  group('存檔壞掉', () {
    const bad = '{"size":9999}';

    test('讀的時候丟出完整錯誤，不當成預設值', () async {
      await store.saveData(data);
      await writeRaw(stampRow, bad);
      await expectLater(
        store.loadData(),
        throwsA(
          isA<TimelineFormatException>().having(
            (e) => e.message,
            'message',
            allOf(contains('時間戳'), contains('size')),
          ),
        ),
      );
    });

    test('不是 JSON、不是物件：也報錯', () async {
      await store.saveData(data);
      for (final raw in ['{{{', '[]', '"x"']) {
        await writeRaw(stampRow, raw);
        await expectLater(
          store.loadData(),
          throwsA(isA<TimelineFormatException>()),
          reason: raw,
        );
      }
    });

    test('改片段、改文字、改設定都不會把壞掉的存檔蓋掉', () async {
      await store.saveData(data);
      await writeRaw(stampRow, bad);
      final clipsBefore = await rawRow(1);
      await expectLater(
        store.changeData((d) => d.append(a)),
        throwsA(isA<TimelineFormatException>()),
      );
      await expectLater(
        store.changeData((d) => d.withTimestamp(const TimestampSettings())),
        throwsA(isA<TimelineFormatException>()),
      );
      await expectLater(store.append(a), throwsA(anything));
      expect(await rawRow(stampRow), bad);
      expect(await rawRow(1), clipsBefore);
    });

    test('清空時間軸（save）：設定也回預設，之後可以再用', () async {
      await store.saveData(data);
      await writeRaw(stampRow, bad);
      await store.save(const []);
      expect(await rawRow(stampRow), isNull);
      final back = await store.loadData();
      expect(back!.clips, isEmpty);
      expect(back.timestamp, const TimestampSettings());
      await store.changeData((d) => d.withTimestamp(custom));
      expect((await store.loadData())!.timestamp, custom);
    });
  });

  test('清空時間軸：設定回預設，模板（第 5 列）不動', () async {
    await store.saveData(data);
    await writeRaw(templateRow, '{"templates":[],"current":null}');
    await store.save(const []);
    expect(await rawRow(stampRow), isNull);
    expect(await rawRow(templateRow), '{"templates":[],"current":null}');
  });

  test('同一個交易：寫設定失敗，片段和文字也不變', () async {
    await store.saveData(const TimelineData(clips: [a]));
    for (final op in ['INSERT', 'UPDATE']) {
      await db.customStatement(
        'CREATE TRIGGER fail_stamp_$op BEFORE $op ON timelines '
        'WHEN NEW.id = $stampRow '
        "BEGIN SELECT RAISE(ABORT, '模擬寫設定失敗'); END;",
      );
    }
    await expectLater(
      store.changeData((d) => d.addText(0, text: '字').withTimestamp(custom)),
      throwsA(anything),
    );
    final back = (await store.loadData())!;
    expect(back.texts, isEmpty);
    expect(back.timestamp, const TimestampSettings());
  });
}
