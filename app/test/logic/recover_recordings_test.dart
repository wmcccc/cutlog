import 'package:app/logic/recover_recordings.dart';
import 'package:flutter_test/flutter_test.dart';

const dir = '/data/user/0/com.cutlog.app/files/videos';

OrphanRecording ok(String name, int frames) =>
    OrphanRecording.readable('$dir/$name', lengthInFrames: frames);

OrphanRecording bad(String name, String error) =>
    OrphanRecording.unreadable('$dir/$name', error: error);

List<String> files(RecoveryPlan plan) => [for (final c in plan.clips) c.file];

void main() {
  test('沒有東西 → 什麼都不加、沒有問題', () {
    final plan = planRecovery(const []);
    expect(plan.clips, isEmpty);
    expect(plan.problems, isEmpty);
  });

  test('一支能讀（手機實測 4.99 秒 → 299 格）→ 整支當一段', () {
    final plan = planRecovery([ok('rec_1765260000123456.mp4', 299)]);

    expect(plan.clips, hasLength(1));
    expect(plan.clips.single.file, '$dir/rec_1765260000123456.mp4');
    expect(plan.clips.single.start, 0);
    expect(plan.clips.single.end, 299);
    expect(plan.problems, isEmpty);
  });

  test('照檔名裡的錄影時間排，不照傳進來的順序', () {
    final plan = planRecovery([
      ok('rec_1765260000000300.mp4', 60),
      ok('rec_1765260000000100.mp4', 60),
      ok('rec_1765260000000200.mp4', 60),
    ]);

    expect(files(plan), [
      '$dir/rec_1765260000000100.mp4',
      '$dir/rec_1765260000000200.mp4',
      '$dir/rec_1765260000000300.mp4',
    ]);
  });

  test('照數字大小排，不是照字母排（9 在 10 前面）', () {
    final plan = planRecovery([ok('rec_10.mp4', 60), ok('rec_9.mp4', 60)]);
    expect(files(plan), ['$dir/rec_9.mp4', '$dir/rec_10.mp4']);
  });

  test('同一微秒：沒編號的在前，再來 _2、_10', () {
    final plan = planRecovery([
      ok('rec_5_10.mp4', 60),
      ok('rec_5_2.mp4', 60),
      ok('rec_5.mp4', 60),
    ]);
    expect(files(plan), [
      '$dir/rec_5.mp4',
      '$dir/rec_5_2.mp4',
      '$dir/rec_5_10.mp4',
    ]);
  });

  test('剛好 10 格留下；9 格、0 格不加，說明幾格、路徑、檔案沒刪', () {
    final plan = planRecovery([
      ok('rec_1.mp4', 10),
      ok('rec_2.mp4', 9),
      ok('rec_3.mp4', 0),
    ]);

    expect(files(plan), ['$dir/rec_1.mp4']);
    expect(plan.problems, hasLength(2));
    expect(
      plan.problems[0],
      allOf(contains('$dir/rec_2.mp4'), contains('9 格'), contains('10 格')),
    );
    expect(
      plan.problems[1],
      allOf(contains('$dir/rec_3.mp4'), contains('0 格')),
    );
    for (final p in plan.problems) {
      expect(p, contains('沒刪'));
    }
  });

  test('讀不了（例：沒有畫面）→ 不加，問題裡有路徑和完整錯誤', () {
    const error = '找不到影像串流（只有封面圖、聲音或完全沒有串流）\n指令：ffprobe ...\n輸出：\n{}';
    final plan = planRecovery([bad('rec_1.mp4', error)]);

    expect(plan.clips, isEmpty);
    expect(
      plan.problems.single,
      allOf(contains('$dir/rec_1.mp4'), contains(error)),
    );
  });

  test('檔名看不出錄影時間 → 就算能讀也不加，列出來', () {
    final names = [
      'rec_.mp4',
      'rec_abc.mp4',
      'rec_12_x.mp4',
      'rec_12_.mp4',
      'rec_12.mov',
      'rec_12',
      'rec_-5.mp4',
      'rec_99999999999999999999.mp4',
    ];
    final plan = planRecovery([for (final n in names) ok(n, 60)]);

    expect(plan.clips, isEmpty);
    expect(plan.problems, hasLength(names.length));
    for (final n in names) {
      expect(
        plan.problems.where((p) => p.contains('$dir/$n\n')),
        hasLength(1),
        reason: n,
      );
    }
  });

  test('排序只看檔名，不看資料夾名稱', () {
    final plan = planRecovery([
      OrphanRecording.readable('/x/rec_1/rec_7.mp4', lengthInFrames: 60),
      OrphanRecording.readable('/x/rec_9/rec_3.mp4', lengthInFrames: 60),
    ]);
    expect(files(plan), ['/x/rec_9/rec_3.mp4', '/x/rec_1/rec_7.mp4']);
  });

  test('長度是負的、路徑空白（程式有錯）→ 不丟例外，列成問題', () {
    final plan = planRecovery([
      ok('rec_1.mp4', -1),
      const OrphanRecording.readable('', lengthInFrames: 60),
    ]);

    expect(plan.clips, isEmpty);
    expect(plan.problems, hasLength(2));
  });

  test('同一個檔傳兩次只加一次', () {
    final plan = planRecovery([ok('rec_1.mp4', 60), ok('rec_1.mp4', 60)]);
    expect(files(plan), ['$dir/rec_1.mp4']);
  });

  test('好壞混在一起：好的照順序加，壞的照路徑排列出來', () {
    final plan = planRecovery([
      bad('rec_4.mp4', '壞了'),
      ok('rec_3.mp4', 60),
      ok('rec_2.mp4', 5),
      ok('rec_1.mp4', 1800),
    ]);

    expect(files(plan), ['$dir/rec_1.mp4', '$dir/rec_3.mp4']);
    expect(plan.problems, hasLength(2));
    expect(plan.problems[0], contains('rec_2.mp4'));
    expect(plan.problems[1], contains('rec_4.mp4'));
  });
}
