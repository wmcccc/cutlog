import 'dart:io';

import 'package:app/media/recording_leftovers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late Directory cache;

  setUp(() {
    root = Directory.systemTemp.createTempSync('camleft');
    cache = Directory('${root.path}/cache')..createSync();
  });

  tearDown(() {
    Process.runSync('chmod', ['-R', 'u+rwx', root.path]);
    root.deleteSync(recursive: true);
  });

  File file(String name, [String content = 'x']) => File('${cache.path}/$name')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  test('刪掉相機錄到一半的 REC*.mp4（套件用 createTempFile，數字可能是負的）', () async {
    final a = file('REC1234567890.mp4');
    final b = file('REC-987.mp4');

    final report = await deleteCameraLeftovers(cache);

    expect(a.existsSync(), isFalse);
    expect(b.existsSync(), isFalse);
    expect(report.deleted, unorderedEquals([a.path, b.path]));
    expect(report.failures, isEmpty);
  });

  test('別的檔案一律不碰：大小寫不同、副檔名不同、照片、我們自己的檔、子資料夾', () async {
    final keep = [
      file('rec123.mp4'),
      file('Rec123.mp4'),
      file('REC123.MP4'),
      file('REC123.mp4.part'),
      file('REC123.jpg'),
      file('CAP123.jpg'),
      file('rec_1765260000000000.mp4'),
      file('xREC1.mp4'),
      file('a.cutlog-tmp.mp4'),
      file('sub/REC1.mp4'),
    ];

    final report = await deleteCameraLeftovers(cache);

    for (final f in keep) {
      expect(f.existsSync(), isTrue, reason: f.path);
    }
    expect(report.deleted, isEmpty);
    expect(report.failures, isEmpty);
  });

  test('名字像但不是檔案（資料夾、捷徑）：不刪，捷徑指到的檔也不受影響', () async {
    final dir = Directory('${cache.path}/REC1.mp4')..createSync();
    final target = File('${root.path}/outside.mp4')..writeAsStringSync('mine');
    final link = Link('${cache.path}/REC2.mp4')..createSync(target.path);

    final report = await deleteCameraLeftovers(cache);

    expect(dir.existsSync(), isTrue);
    expect(link.existsSync(), isTrue);
    expect(target.readAsStringSync(), 'mine');
    expect(report.deleted, isEmpty);
  });

  test('快取資料夾不存在 → 什麼都不做，不算錯', () async {
    final report = await deleteCameraLeftovers(Directory('${root.path}/none'));

    expect(report.deleted, isEmpty);
    expect(report.failures, isEmpty);
  });

  test('刪不掉：不丟例外，記在 failures（含路徑）', () async {
    final stuck = file('REC1.mp4');
    Process.runSync('chmod', ['u-w', cache.path]);

    final report = await deleteCameraLeftovers(cache);

    expect(stuck.existsSync(), isTrue);
    expect(report.failures, hasLength(1));
    expect(report.failures.single, contains(stuck.path));
  });

  test('讀不了資料夾：記在 failures（含資料夾路徑）', () async {
    file('REC1.mp4');
    Process.runSync('chmod', ['u-r', cache.path]);

    final report = await deleteCameraLeftovers(cache);

    expect(report.failures, hasLength(1));
    expect(report.failures.single, contains(cache.path));
  });
}
