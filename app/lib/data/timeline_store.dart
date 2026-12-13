import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import '../logic/clip.dart';
import '../logic/favorite_colors.dart';
import '../logic/favorite_colors.dart'
    as favorites
    show addFavorite, removeFavorite;
import '../logic/text_item.dart';
import '../logic/text_json.dart';
import '../logic/timeline.dart';
import '../logic/timeline_data.dart';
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

  /// 文字存在同一張表的第三列（片段那份的格式不變）。
  static const _textRowId = 3;

  /// 存時間軸（只有片段，文字清空），覆蓋舊的。「清空時間軸」走這條，
  /// 所以連壞掉的文字存檔也一起清掉。寫入失敗時丟出原本的錯誤，舊資料不會變。
  Future<void> save(List<Clip> clips) => saveData(TimelineData(clips: clips));

  /// 存片段和文字，覆蓋舊的；兩份在同一個交易裡，一份寫失敗兩份都不變。
  Future<void> saveData(TimelineData data) async {
    validateTexts(data.clips, data.texts);
    final clipsJson = encodeTimeline(data.clips);
    final textsJson = encodeTexts(data.texts);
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
        (data) => TimelineData(clips: edit(data.clips), texts: data.texts),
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

  /// 常用色存在同一張表的第四列。不屬於時間軸：清空、存、改時間軸都不碰它。
  static const _favoriteRowId = 4;

  /// 讀常用色（最舊的在前）。從來沒存過是空的；存檔讀不懂時丟
  /// [FavoriteColorsException]，不當成「沒有常用色」。
  Future<List<int>> loadFavorites() async {
    final row = await (_db.select(
      _db.timelines,
    )..where((t) => t.id.equals(_favoriteRowId))).getSingleOrNull();
    return row == null ? const [] : decodeFavorites(row.json);
  }

  /// 收藏一個顏色，回傳收藏後的清單（規則見 [addFavorite]）。存檔讀不懂時丟錯、不覆蓋。
  Future<List<int>> addFavorite(int color) =>
      _changeFavorites((list) => favorites.addFavorite(list, color));

  Future<List<int>> removeFavorite(int color) =>
      _changeFavorites((list) => favorites.removeFavorite(list, color));

  Future<List<int>> _changeFavorites(List<int> Function(List<int>) edit) {
    return _db.transaction(() async {
      final next = edit(await loadFavorites());
      await _put(_favoriteRowId, encodeFavorites(next));
      return next;
    });
  }

  /// 讀片段和文字。從來沒存過回傳 `null`；沒有文字那份（舊存檔）文字是空的；
  /// 任何一份讀不懂、或文字跟片段對不上，丟出 [TimelineFormatException]。
  Future<TimelineData?> loadData() async {
    final clips = await load();
    if (clips == null) return null;
    final row = await (_db.select(
      _db.timelines,
    )..where((t) => t.id.equals(_textRowId))).getSingleOrNull();
    final texts = row == null ? const <TextItem>[] : decodeTexts(row.json);
    validateTexts(clips, texts);
    return TimelineData(clips: clips, texts: texts);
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
