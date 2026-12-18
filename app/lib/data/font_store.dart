import 'package:drift/drift.dart' show Value;

import '../logic/text_font.dart';
import 'app_database.dart';

/// 把匯入的字型清單存進資料庫，放在同一張表的第 7 列（寫法照 `TemplateStore`）：
/// 清空時間軸不會動到字型清單，字型清單壞掉也不影響時間軸和模板。
/// 第 1～3、5、6 列已經有人用，第 4 列以前存過常用色，不能拿來用。
class FontStore {
  FontStore(this._db);

  final AppDatabase _db;

  static const _rowId = 7;

  /// 讀出全部匯入的字型；從來沒存過是空的。存檔讀不懂時丟 `TimelineFormatException`。
  Future<List<ImportedFont>> load() async {
    final row = await (_db.select(
      _db.timelines,
    )..where((t) => t.id.equals(_rowId))).getSingleOrNull();
    if (row == null) return const [];
    return decodeFonts(row.json);
  }

  /// 讀出 → 改 → 寫回，包在一個交易裡。
  /// 存檔讀不懂或 [edit] 丟錯時什麼都不寫（壞掉的存檔原封不動）。
  Future<List<ImportedFont>> change(
    List<ImportedFont> Function(List<ImportedFont>) edit,
  ) {
    return _db.transaction(() async {
      final changed = edit(await load());
      await _db
          .into(_db.timelines)
          .insertOnConflictUpdate(
            TimelinesCompanion.insert(
              id: const Value(_rowId),
              json: encodeFonts(changed),
            ),
          );
      return changed;
    });
  }

  /// 清空字型清單（連壞掉的存檔一起刪掉）。
  Future<void> clear() =>
      (_db.delete(_db.timelines)..where((t) => t.id.equals(_rowId))).go();
}
