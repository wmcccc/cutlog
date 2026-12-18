import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import '../logic/clip.dart';
import '../logic/text_item.dart';
import '../logic/text_json.dart';
import '../logic/timeline.dart';
import '../logic/timeline_data.dart';
import '../logic/timeline_json.dart';
import '../logic/timestamp.dart';
import '../logic/video_source.dart';
import 'app_database.dart';

/// 把時間軸（一份 JSON）存進資料庫、再讀出來。
/// 這裡只管存讀；剪點合不合理要知道影片長度，由呼叫的人用 [validateClip] 檢查。
class TimelineStore {
  TimelineStore(this._db);

  final AppDatabase _db;

  /// 目前只有一份時間軸，固定存在這一列。
  static const _rowId = 1;

  /// 文字存在同一張表的第三列（片段那份的格式不變）。
  static const _textRowId = 3;

  /// 時間戳設定（開關、樣式）存第六列（第 5 列是模板，見 `template_store.dart`）。
  /// 跟預設一樣就不留這一列，舊存檔也沒有這一列。
  static const _stampRowId = 6;

  /// 存時間軸（只有片段，文字清空），覆蓋舊的。「清空時間軸」走這條，
  /// 所以連壞掉的文字存檔也一起清掉。寫入失敗時丟出原本的錯誤，舊資料不會變。
  Future<void> save(List<Clip> clips) => saveData(TimelineData(clips: clips));

  /// 存片段和文字，覆蓋舊的；兩份在同一個交易裡，一份寫失敗兩份都不變。
  Future<void> saveData(TimelineData data) async {
    validateTexts(data.clips, data.texts);
    final clipsJson = encodeTimeline(data.clips);
    final textsJson = encodeTexts(data.texts);
    final stampJson = encodeTimestamp(data.timestamp);
    await _db.transaction(() async {
      await _put(_rowId, clipsJson);
      // 沒有文字就不留那一列（跟舊存檔一樣）；清空時壞掉的文字存檔也跟著清掉
      if (data.texts.isEmpty) {
        await (_db.delete(
          _db.timelines,
        )..where((t) => t.id.equals(_textRowId))).go();
      } else {
        await _put(_textRowId, textsJson);
      }
      if (data.timestamp == const TimestampSettings()) {
        await (_db.delete(
          _db.timelines,
        )..where((t) => t.id.equals(_stampRowId))).go();
      } else {
        await _put(_stampRowId, stampJson);
      }
    });
  }

  Future<void> _put(int id, String json) => _db
      .into(_db.timelines)
      .insertOnConflictUpdate(
        TimelinesCompanion.insert(id: Value(id), json: json),
      );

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
  /// 文字原樣帶著；改完的片段跟文字對不上時丟 [TimelineFormatException]，什麼都不存。
  Future<List<Clip>> change(List<Clip> Function(List<Clip>) edit) async =>
      (await changeData(
        (data) => TimelineData(
          clips: edit(data.clips),
          texts: data.texts,
          timestamp: data.timestamp,
        ),
      )).clips;

  /// 同 [change]，但片段和文字一起改。文字存檔讀不懂時丟錯，不覆蓋。
  Future<TimelineData> changeData(TimelineData Function(TimelineData) edit) {
    return _db.transaction(() async {
      final current = await loadData() ?? const TimelineData();
      final before = current.clips;
      final changedData = edit(current);
      final changed = changedData.clips;
      await saveData(changedData);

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
      return changedData;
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

  // 第 4 列曾經存「常用色」（2026-12-18 拿掉這功能）。已經存過的手機裡還留著，
  // 程式不再讀也不寫它；不要把這個 id 拿去別的用途。

  /// 讀片段、文字和時間戳設定。從來沒存過回傳 `null`；沒有文字那份（舊存檔）文字是空的；
  /// 任何一份讀不懂、或文字跟片段對不上，丟出 [TimelineFormatException]。
  Future<TimelineData?> loadData() async {
    final clips = await load();
    if (clips == null) return null;
    final row = await (_db.select(
      _db.timelines,
    )..where((t) => t.id.equals(_textRowId))).getSingleOrNull();
    final texts = row == null ? const <TextItem>[] : decodeTexts(row.json);
    validateTexts(clips, texts);
    final stamp = await (_db.select(
      _db.timelines,
    )..where((t) => t.id.equals(_stampRowId))).getSingleOrNull();
    return TimelineData(
      clips: clips,
      texts: texts,
      timestamp: stamp == null
          ? const TimestampSettings()
          : decodeTimestamp(stamp.json),
    );
  }

  /// 只讀片段。從來沒存過回傳 `null`；存的內容讀不懂時丟出 [TimelineFormatException]。
  Future<List<Clip>?> load() async {
    final row = await (_db.select(
      _db.timelines,
    )..where((t) => t.id.equals(_rowId))).getSingleOrNull();
    if (row == null) return null;
    return decodeTimeline(row.json);
  }
}
