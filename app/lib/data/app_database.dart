import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_database.g.dart';

/// 存時間軸的表。目前只有一份時間軸，所以整張表只會有一列（id 固定是 1）。
class Timelines extends Table {
  IntColumn get id => integer()();
  TextColumn get json => text()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [Timelines])
class AppDatabase extends _$AppDatabase {
  /// 不給 [executor] 時，打開手機上的正式資料庫檔；測試時傳記憶體或暫存檔。
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'cutlog'));

  @override
  int get schemaVersion => 1;
}
