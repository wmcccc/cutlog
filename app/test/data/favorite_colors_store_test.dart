// 常用色存檔：不屬於時間軸，清空時間軸不能把它清掉；壞資料不能被蓋掉。
import 'package:app/data/app_database.dart';
import 'package:app/data/timeline_store.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/favorite_colors.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

const a = Clip(file: '/app/videos/rec_1.mp4', start: 0, end: 600);

/// 常用色存在第 4 列（1 時間軸、2 要刪的影片、3 文字）。
const favoriteRow = 4;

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

  test('從來沒存過：空清單，也不會多出那一列', () async {
    expect(await store.loadFavorites(), isEmpty);
    expect(await rawRow(favoriteRow), isNull);
  });

  test('收藏、重開（換一個 store 讀同一個資料庫）還在，順序是最舊的在前', () async {
    await store.addFavorite(0xFF0000);
    await store.addFavorite(0x00FF00);
    expect(await TimelineStore(db).loadFavorites(), [0xFF0000, 0x00FF00]);
    expect(await rawRow(favoriteRow), '["#FF0000","#00FF00"]');
  });

  test('同色不重複；滿 36 個擠掉最舊的', () async {
    await store.addFavorite(1);
    await store.addFavorite(1);
    expect(await store.loadFavorites(), [1]);
    for (var i = 2; i <= 37; i++) {
      await store.addFavorite(i);
    }
    final list = await store.loadFavorites();
    expect(list, hasLength(36));
    expect(list.first, 2);
    expect(list.last, 37);
  });

  test('刪掉一個', () async {
    await store.addFavorite(1);
    await store.addFavorite(2);
    expect(await store.removeFavorite(1), [2]);
    expect(await store.loadFavorites(), [2]);
  });

  test('清空時間軸、存時間軸、改時間軸，常用色都還在', () async {
    await store.addFavorite(0xABCDEF);
    await store.save([a]);
    await store.save(const []);
    await store.change((clips) => [...clips, a]);
    expect(await store.loadFavorites(), [0xABCDEF]);
  });

  test('存常用色不影響時間軸那幾列', () async {
    await store.save([a]);
    final before = await rawRow(1);
    await store.addFavorite(5);
    expect(await rawRow(1), before);
    expect(await rawRow(2), isNull);
    expect(await rawRow(3), isNull);
  });

  test('存檔被改壞：讀的時候丟錯；收藏、刪除也丟錯，而且不蓋掉壞資料', () async {
    await writeRaw(favoriteRow, '["red"]');
    await expectLater(
      store.loadFavorites(),
      throwsA(isA<FavoriteColorsException>()),
    );
    await expectLater(
      store.addFavorite(1),
      throwsA(isA<FavoriteColorsException>()),
    );
    await expectLater(
      store.removeFavorite(1),
      throwsA(isA<FavoriteColorsException>()),
    );
    expect(await rawRow(favoriteRow), '["red"]');
  });

  test('收藏的顏色超出範圍：丟錯、不存', () async {
    await expectLater(store.addFavorite(-1), throwsArgumentError);
    expect(await rawRow(favoriteRow), isNull);
  });
}
