import 'package:drift/drift.dart' show Value;

import '../logic/text_template.dart';
import 'app_database.dart';

/// 把文字模板存進資料庫。放在同一張表的第 5 列，跟時間軸（第 1～3 列）分開：
/// 清空時間軸不會動到模板，模板壞掉也不影響時間軸。
/// 第 4 列以前存過常用色，不能拿來用。第 9 步做專案時再決定要不要搬成獨立的表。
class TemplateStore {
  TemplateStore(this._db);

  final AppDatabase _db;

  static const _rowId = 5;

  /// 讀出全部模板；從來沒存過是空的。存檔讀不懂時丟 `TimelineFormatException`。
  Future<TemplateData> load() async {
    final row = await (_db.select(
      _db.timelines,
    )..where((t) => t.id.equals(_rowId))).getSingleOrNull();
    if (row == null) return const TemplateData();
    return decodeTemplates(row.json);
  }

  /// 讀出 → 改 → 寫回，包在一個交易裡，同時改也不會互相蓋掉。
  /// 存檔讀不懂或 [edit] 丟錯時什麼都不寫（壞掉的存檔原封不動）。
  Future<TemplateData> change(TemplateData Function(TemplateData) edit) {
    return _db.transaction(() async {
      final changed = edit(await load());
      await _db
          .into(_db.timelines)
          .insertOnConflictUpdate(
            TimelinesCompanion.insert(
              id: const Value(_rowId),
              json: encodeTemplates(changed),
            ),
          );
      return changed;
    });
  }

  /// 清空模板（連壞掉的存檔一起刪掉），之後從零開始。
  Future<void> clear() =>
      (_db.delete(_db.timelines)..where((t) => t.id.equals(_rowId))).go();
}
