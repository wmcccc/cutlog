import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import '../logic/clip.dart';
import '../logic/timeline.dart';
import '../logic/timeline_json.dart';
import '../logic/video_source.dart';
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
      change((clips) => appendClip(clips, clip));

  /// 一次加好幾段到最後面（照傳進來的順序）。全部加好或一段都不加。
  Future<List<Clip>> appendAll(List<Clip> added) =>
      change((clips) => [...clips, ...added]);

  /// 改第 [index] 段的剪點（規則見 [replaceClip]），回傳改完的時間軸。
  Future<List<Clip>> replaceAt(int index, Clip clip) =>
      change((clips) => replaceClip(clips, index, clip));

  /// 讀出 → 改 → 寫回，整個包在一個交易裡。
  /// 同時記下「改完後時間軸不再用的影片檔」，下次開 app 才刪（見 [pendingDeletes]）。
  Future<List<Clip>> change(List<Clip> Function(List<Clip>) edit) {
    return _db.transaction(() async {
      final before = await load() ?? const <Clip>[];
      final changed = edit(before);
      await save(changed);

      final used = {for (final clip in changed) clip.file};
      final removed = {
        for (final clip in before)
          if (!used.contains(clip.file) && !isContentUri(clip.file)) clip.file,
      };
      final pending = await pendingDeletes();
      final next = {...pending, ...removed}.difference(used);
      if (next.length != pending.length || !next.containsAll(pending)) {
        await setPendingDeletes(next);
      }
      return changed;
    });
  }

  /// 存在同一張表的第二列（一份字串清單），不用改資料庫格式。
  static const _pendingRowId = 2;

  /// 被刪掉、下次開 app 要刪的影片檔。讀不懂時丟 [FormatException]。
  Future<Set<String>> pendingDeletes() async {
    final row = await (_db.select(
      _db.timelines,
    )..where((t) => t.id.equals(_pendingRowId))).getSingleOrNull();
    if (row == null) return {};
    final json = jsonDecode(row.json);
    if (json is! List || json.any((f) => f is! String)) {
      throw FormatException('要刪的影片清單讀不懂：${row.json}');
    }
    return json.cast<String>().toSet();
  }

  Future<void> setPendingDeletes(Set<String> files) => _db
      .into(_db.timelines)
      .insertOnConflictUpdate(
        TimelinesCompanion.insert(
          id: const Value(_pendingRowId),
          json: jsonEncode(files.toList()..sort()),
        ),
      );

  /// 讀時間軸。從來沒存過回傳 `null`；存的內容讀不懂時丟出 [TimelineFormatException]。
  Future<List<Clip>?> load() async {
    final row = await (_db.select(
      _db.timelines,
    )..where((t) => t.id.equals(_rowId))).getSingleOrNull();
    if (row == null) return null;
    return decodeTimeline(row.json);
  }
}
