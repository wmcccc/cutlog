import 'package:drift/drift.dart' show Value;

import '../logic/clip.dart';
import '../logic/timeline_json.dart';
import 'app_database.dart';

/// 把時間軸（一份 JSON）存進資料庫、再讀出來。
/// 這裡只管存讀；剪點合不合理要知道影片長度，由呼叫的人用 [validateClip] 檢查。
class TimelineStore {
  TimelineStore(this._db);

  final AppDatabase _db;

  /// 目前只有一份時間軸，固定存在這一列。
  static const _rowId = 1;

  /// 存時間軸，覆蓋舊的。寫入失敗時丟出原本的錯誤，舊資料不會變。
  Future<void> save(List<Clip> clips) {
    final json = encodeTimeline(clips);
    return _db.transaction(() async {
      await _db
          .into(_db.timelines)
          .insertOnConflictUpdate(
            TimelinesCompanion.insert(id: const Value(_rowId), json: json),
          );
    });
  }

  /// 讀時間軸。從來沒存過回傳 `null`；存的內容讀不懂時丟出 [TimelineFormatException]。
  Future<List<Clip>?> load() async {
    final row = await (_db.select(
      _db.timelines,
    )..where((t) => t.id.equals(_rowId))).getSingleOrNull();
    if (row == null) return null;
    return decodeTimeline(row.json);
  }
}
