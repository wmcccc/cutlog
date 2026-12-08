import 'package:app/logic/export_name.dart';
import 'package:flutter_test/flutter_test.dart';

bool free(String name) => false;

void main() {
  String name(DateTime time, {Set<String> taken = const {}}) =>
      exportFileName(time, isTaken: taken.contains);

  test('1. 月、日、時、分、秒不足兩位補 0', () {
    expect(name(DateTime(2026, 1, 2, 3, 4, 5)), 'cutlog_20260102_030405.mp4');
  });

  test('2. 兩位數照樣', () {
    expect(
      name(DateTime(2026, 12, 18, 23, 45, 59)),
      'cutlog_20261218_234559.mp4',
    );
  });

  test('3. 跨年的前後一秒', () {
    expect(
      name(DateTime(2026, 12, 31, 23, 59, 59, 999)),
      'cutlog_20261231_235959.mp4',
    );
    expect(name(DateTime(2027)), 'cutlog_20270101_000000.mp4');
  });

  test('4. 傳進 UTC 時間也用手機的本地時間', () {
    final utc = DateTime.utc(2026, 6, 15, 20, 30, 40);
    expect(name(utc), name(utc.toLocal()));
  });

  test('5. 檔名被用掉 → _2；再被用掉 → _3', () {
    final time = DateTime(2026, 12, 8, 10, 0, 0);
    expect(
      name(time, taken: {'cutlog_20261208_100000.mp4'}),
      'cutlog_20261208_100000_2.mp4',
    );
    expect(
      name(
        time,
        taken: {'cutlog_20261208_100000.mp4', 'cutlog_20261208_100000_2.mp4'},
      ),
      'cutlog_20261208_100000_3.mp4',
    );
  });

  test('6. 只有 _2 被用掉：原本的名字沒人用就用原本的', () {
    expect(
      name(DateTime(2026, 12, 8, 10), taken: {'cutlog_20261208_100000_2.mp4'}),
      'cutlog_20261208_100000.mp4',
    );
  });

  test('7. 一直都說被用掉：丟錯，不會無限迴圈', () {
    expect(
      () => exportFileName(DateTime(2026), isTaken: (_) => true),
      throwsStateError,
    );
  });

  test('8. 查檔名時丟錯：原樣往外丟', () {
    expect(
      () => exportFileName(
        DateTime(2026),
        isTaken: (_) => throw const FormatException('boom'),
      ),
      throwsFormatException,
    );
  });
}
