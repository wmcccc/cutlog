// 模板存檔：存在時間軸以外，錯了會弄丟使用者的模板。
import 'dart:io';

import 'package:app/data/app_database.dart';
import 'package:app/data/template_store.dart';
import 'package:app/data/timeline_store.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../logic/text_helpers.dart';

const a = Clip(file: '/app/videos/rec_1.mp4', start: 0, end: 600);

/// 模板存在第 5 列（第 4 列以前存過常用色，不能用）。
const templateRow = 5;

void main() {
  late AppDatabase db;
  late TemplateStore templates;
  late TimelineStore timeline;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    templates = TemplateStore(db);
    timeline = TimelineStore(db);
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

  const yellow = TextLook(color: 0xFFD400, y: 0.9);

  test('從來沒存過：空清單、不報錯', () async {
    final data = await templates.load();
    expect(data.templates, isEmpty);
    expect(data.current, isNull);
  });

  test('舊資料庫只有時間軸那幾列：模板是空的', () async {
    await timeline.save([a]);
    expect((await templates.load()).templates, isEmpty);
  });

  test('存模板、設目前模板：讀得回來，存在第 5 列', () async {
    await templates.change((d) => d.add(yellow));
    final data = await templates.change((d) => d.setCurrent('模板1'));
    expect(data.current, '模板1');
    final back = await templates.load();
    expect(back.templates.single.name, '模板1');
    expect(back.templates.single.look, yellow);
    expect(back.current, '模板1');
    expect(await rawRow(templateRow), isNotNull);
  });

  test('清空時間軸、刪光片段之後，模板還在', () async {
    await timeline.save([a]);
    await templates.change((d) => d.add(yellow));
    await timeline.save(const []);
    expect((await templates.load()).templates, hasLength(1));
    await timeline.changeData((d) => const TimelineData());
    expect((await templates.load()).templates, hasLength(1));
  });

  test('存模板不動時間軸那幾列', () async {
    final data = put(const TimelineData(clips: [a]), [('甲', 60)]);
    await timeline.saveData(data);
    await timeline.setPendingDeletes({'/x.mp4'});
    final before = [
      for (final i in [1, 2, 3]) await rawRow(i),
    ];
    await templates.change((d) => d.add(yellow));
    expect([
      for (final i in [1, 2, 3]) await rawRow(i),
    ], before);
  });

  test('模板存檔壞掉：時間軸照常讀寫', () async {
    await writeRaw(templateRow, '{壞掉');
    await timeline.save([a]);
    expect((await timeline.load())!.single.file, a.file);
    await timeline.append(a);
    expect(await timeline.load(), hasLength(2));
  });

  test('模板存檔壞掉：讀、存都丟錯，壞掉的原封不動', () async {
    await writeRaw(templateRow, '{壞掉');
    await expectLater(
      templates.load(),
      throwsA(isA<TimelineFormatException>()),
    );
    await expectLater(
      templates.change((d) => d.add(yellow)),
      throwsA(isA<TimelineFormatException>()),
    );
    expect(await rawRow(templateRow), '{壞掉');
  });

  test('時間軸存檔壞掉：模板照常讀寫', () async {
    await writeRaw(1, '{壞掉');
    await templates.change((d) => d.add(yellow));
    expect((await templates.load()).templates, hasLength(1));
    expect(await rawRow(1), '{壞掉');
  });

  test('清空模板：壞掉的存檔被刪掉，之後可以重新存', () async {
    await writeRaw(templateRow, '{壞掉');
    await templates.clear();
    expect(await rawRow(templateRow), isNull);
    expect((await templates.load()).templates, isEmpty);
    await templates.change((d) => d.add(yellow));
    expect((await templates.load()).templates, hasLength(1));
  });

  test('編輯函式丟錯：存檔不變', () async {
    await templates.change((d) => d.add(yellow));
    final before = await rawRow(templateRow);
    await expectLater(
      templates.change((d) => d.delete('模板9')),
      throwsA(anything),
    );
    expect(await rawRow(templateRow), before);
  });

  test('同時存兩個模板：兩個都留下，名字不撞', () async {
    await Future.wait([
      templates.change((d) => d.add(yellow)),
      templates.change((d) => d.add(const TextLook(size: 99))),
    ]);
    final names = (await templates.load()).templates.map((t) => t.name);
    expect(names, ['模板1', '模板2']);
  });

  test('換一個資料庫連線重開：模板和目前模板都在', () async {
    final dir = Directory.systemTemp.createTempSync('cutlog_tpl_test_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/cutlog.sqlite');
    final first = AppDatabase(NativeDatabase(file));
    final s1 = TemplateStore(first);
    await s1.change((d) => d.add(yellow));
    await s1.change((d) => d.setCurrent('模板1'));
    await first.close();

    final second = AppDatabase(NativeDatabase(file));
    addTearDown(second.close);
    final back = await TemplateStore(second).load();
    expect(back.current, '模板1');
    expect(back.templates.single.look, yellow);
  });
}
