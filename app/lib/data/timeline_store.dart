import 'package:drift/drift.dart' show Value;

import '../logic/clip.dart';
import '../logic/timeline.dart';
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

  /// 加一段到最後面，回傳加完的時間軸。讀和寫在同一個交易裡，
  /// 同時加好幾段也不會互相蓋掉；舊資料讀不懂時丟錯，不覆蓋。
  Future<List<Clip>> append(Clip clip) =>
      _change((clips) => appendClip(clips, clip));

  /// 一次加好幾段到最後面（照傳進來的順序）。全部加好或一段都不加。
  Future<List<Clip>> appendAll(List<Clip> added) =>
      _change((clips) => [...clips, ...added]);

  /// 改第 [index] 段的剪點（規則見 [replaceClip]），回傳改完的時間軸。
  Future<List<Clip>> replaceAt(int index, Clip clip) =>
      _change((clips) => replaceClip(clips, index, clip));

  /// 讀出 → 改 → 寫回，整個包在一個交易裡。
  Future<List<Clip>> _change(List<Clip> Function(List<Clip>) change) {
    return _db.transaction(() async {
      final changed = change(await load() ?? const []);
      await save(changed);
      return changed;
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
