// 匯入字型清單的存檔：存在第 7 列，壞了不能影響時間軸和模板。
import 'package:app/data/app_database.dart';
import 'package:app/data/font_store.dart';
import 'package:app/data/template_store.dart';
import 'package:app/data/timeline_store.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/text_font.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const fontRow = 7;
const a = Clip(file: '/app/videos/rec_1.mp4', start: 0, end: 600);

const hand = ImportedFont(
  id: 'u_0123abcd',
  name: '手寫',
  uri: 'content://fonts/1',
  size: 1234,
);

void main() {
  late AppDatabase db;
  late FontStore fonts;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    fonts = FontStore(db);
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

  test('從來沒存過：空清單、不報錯', () async {
    expect(await fonts.load(), isEmpty);
  });

  test('存了讀得回來，存在第 7 列', () async {
    await fonts.change((l) => [...l, hand]);
    expect(await fonts.load(), [hand]);
    expect(await rawRow(fontRow), isNotNull);
  });

  test('存字型不動時間軸和模板那幾列', () async {
    await TimelineStore(db).save([a]);
    await TemplateStore(db).change((d) => d.add(const TextLook()));
    final before = [
      for (final i in [1, 2, 3, 5]) await rawRow(i),
    ];
    await fonts.change((l) => [...l, hand]);
    expect([
      for (final i in [1, 2, 3, 5]) await rawRow(i),
    ], before);
  });

  test('字型存檔壞掉：時間軸和模板照常讀寫', () async {
    await writeRaw(fontRow, '{壞掉');
    await TimelineStore(db).save([a]);
    expect((await TimelineStore(db).load())!.single.file, a.file);
    await TemplateStore(db).change((d) => d.add(const TextLook()));
    expect((await TemplateStore(db).load()).templates, hasLength(1));
  });

  test('字型存檔壞掉：讀、存都丟錯，壞掉的原封不動', () async {
    await writeRaw(fontRow, '{壞掉');
    await expectLater(fonts.load(), throwsA(isA<TimelineFormatException>()));
    await expectLater(
      fonts.change((l) => [...l, hand]),
      throwsA(isA<TimelineFormatException>()),
    );
    expect(await rawRow(fontRow), '{壞掉');
  });

  test('改的函式丟錯：什麼都不寫', () async {
    await fonts.change((l) => [...l, hand]);
    final before = await rawRow(fontRow);
    await expectLater(
      fonts.change((l) => throw StateError('不行')),
      throwsA(isA<StateError>()),
    );
    expect(await rawRow(fontRow), before);
  });

  test('清空：連壞掉的存檔一起刪掉', () async {
    await writeRaw(fontRow, '{壞掉');
    await fonts.clear();
    expect(await fonts.load(), isEmpty);
    expect(await rawRow(fontRow), isNull);
  });
}
