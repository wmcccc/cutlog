import 'dart:io';

import 'package:app/media/video_keeper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late String base;
  late String cache;

  setUp(() {
    root = Directory.systemTemp.createTempSync('keeper');
    base = '${root.path}/files';
    cache = '${root.path}/cache';
    Directory(base).createSync();
    Directory(cache).createSync();
  });

  tearDown(() => root.deleteSync(recursive: true));

  File picked(String name, [String content = 'video']) =>
      File('$cache/$name')..writeAsStringSync(content);

  MoveVideoKeeper keeper() => MoveVideoKeeper(() async => base);

  group('方法 1：搬進正式資料夾', () {
    test('搬進 videos/，暫存區不留東西，內容一樣，副檔名保留', () async {
      final source = picked('5092.mp4', 'abc');

      final kept = await keeper().keepRecording(source.path);

      expect(kept, startsWith('$base/videos/'));
      expect(kept, endsWith('.mp4'));
      expect(File(kept).readAsStringSync(), 'abc');
      expect(source.existsSync(), isFalse);
    });

    test('同名的兩支各有各的新檔名，不覆蓋', () async {
      final k = keeper();
      final first = await k.keepRecording(picked('a.mp4', '1').path);
      final second = await k.keepRecording(picked('a.mp4', '2').path);

      expect(first, isNot(second));
      expect(File(first).readAsStringSync(), '1');
      expect(File(second).readAsStringSync(), '2');
    });

    test('時間相同、檔名已存在也不覆蓋', () async {
      final k = MoveVideoKeeper(() async => base, now: () => DateTime(2026));
      final first = await k.keepRecording(picked('a.mp4', '1').path);
      final other = MoveVideoKeeper(
        () async => base,
        now: () => DateTime(2026),
      );
      final second = await other.keepRecording(picked('b.mp4', '2').path);

      expect(second, isNot(first));
      expect(File(first).readAsStringSync(), '1');
    });

    test('中文、空白的路徑；沒有副檔名', () async {
      Directory('$cache/我的 資料').createSync();
      final a = picked('我的 資料/影 片.MOV');
      final b = picked('noext');

      expect(await keeper().keepRecording(a.path), endsWith('.MOV'));
      final kept = await keeper().keepRecording(b.path);
      expect(kept.split('/').last, isNot(contains('.')));
    });

    test('來源不存在 → 完整錯誤含路徑', () async {
      await expectLater(
        keeper().keepRecording('$cache/none.mp4'),
        throwsA(
          isA<VideoKeepException>().having(
            (e) => e.message,
            'message',
            contains('$cache/none.mp4'),
          ),
        ),
      );
    });

    test('資料夾建不出來（被檔案占住）→ 錯誤，原檔還在、沒有改用複製', () async {
      File('$base/videos').writeAsStringSync('x');
      final source = picked('a.mp4');

      await expectLater(
        keeper().keepRecording(source.path),
        throwsA(isA<VideoKeepException>()),
      );
      expect(source.existsSync(), isTrue);
    });

    test('找不到正式資料夾 → 錯誤', () async {
      final k = MoveVideoKeeper(() async => throw StateError('沒有資料夾'));
      await expectLater(
        k.keepRecording(picked('a.mp4').path),
        throwsA(
          isA<VideoKeepException>().having(
            (e) => e.message,
            'message',
            contains('沒有資料夾'),
          ),
        ),
      );
    });

    test('release 刪掉自己搬進來的；本來就不見不算錯', () async {
      final k = keeper();
      final kept = await k.keepRecording(picked('a.mp4').path);

      expect(await k.release(kept), isNull);
      expect(File(kept).existsSync(), isFalse);
      expect(await k.release(kept), isNull);
    });

    test('release 絕不刪資料夾外面的檔案（資料庫可能被手動改過）', () async {
      final outside = picked('mine.mp4');
      final sneaky = '$base/videos/../../cache/mine.mp4';
      Directory('$base/videos').createSync();

      for (final path in [outside.path, sneaky, '$base/videos', '']) {
        expect(await keeper().release(path), isNotNull, reason: path);
      }
      expect(outside.existsSync(), isTrue);
    });

    test('release 刪不掉 → 回傳完整錯誤', () async {
      final k = keeper();
      // 同名的「非空資料夾」：用刪檔案的方式刪不掉
      Directory('$base/videos/dir.mp4/x').createSync(recursive: true);

      final problem = await k.release('$base/videos/dir.mp4');

      expect(problem, contains('dir.mp4'));
    });

    test('殘留：列出沒被用到的，不刪', () async {
      final k = keeper();
      final used = await k.keepRecording(picked('a.mp4').path);
      final unused = await k.keepRecording(picked('b.mp4').path);

      expect(await k.leftovers(used), [unused]);
      expect(await k.leftovers(null), unorderedEquals([used, unused]));
      expect(File(unused).existsSync(), isTrue);
    });

    test('還沒有 videos 資料夾 → 沒有殘留', () async {
      expect(await keeper().leftovers(null), isEmpty);
    });
  });

  group('錄好的影片（檔名 rec_ 開頭）', () {
    test('keepRecording：搬進 videos/、檔名 rec_<微秒>.mp4，暫存區不留，內容一樣', () async {
      final k = MoveVideoKeeper(
        () async => base,
        now: () => DateTime.fromMicrosecondsSinceEpoch(1765260000123456),
      );
      final source = picked('REC8812345.mp4', 'abc');

      final kept = await k.keepRecording(source.path);

      expect(kept, '$base/videos/rec_1765260000123456.mp4');
      expect(File(kept).readAsStringSync(), 'abc');
      expect(source.existsSync(), isFalse);
    });

    test('keepRecording 同一微秒兩支：第二支 _2，不覆蓋', () async {
      DateTime same() => DateTime.fromMicrosecondsSinceEpoch(1765260000000000);
      final k = MoveVideoKeeper(() async => base, now: same);
      final first = await k.keepRecording(picked('REC1.mp4', '1').path);
      final second = await k.keepRecording(picked('REC2.mp4', '2').path);

      expect(first, '$base/videos/rec_1765260000000000.mp4');
      expect(second, '$base/videos/rec_1765260000000000_2.mp4');
      expect(File(first).readAsStringSync(), '1');
      expect(File(second).readAsStringSync(), '2');
    });

    test('keepRecording 來源不存在 → 完整錯誤含路徑', () async {
      await expectLater(
        keeper().keepRecording('$cache/REC404.mp4'),
        throwsA(
          isA<VideoKeepException>().having(
            (e) => e.message,
            'message',
            contains('$cache/REC404.mp4'),
          ),
        ),
      );
    });

    test('orphanRecordings：只列沒用到的 rec_，不列 video_，不刪', () async {
      final k = keeper();
      final usedRec = await k.keepRecording(picked('REC1.mp4').path);
      final lostRec = await k.keepRecording(picked('REC2.mp4').path);
      Directory('$base/videos').createSync(recursive: true);
      final lostImport = '$base/videos/video_1.mp4';
      File(lostImport).writeAsStringSync('video');

      expect(await k.orphanRecordings({usedRec}), [lostRec]);
      expect(File(lostRec).existsSync(), isTrue);
      expect(File(lostImport).existsSync(), isTrue);
    });

    test('orphanRecordings：大小寫、沒底線、子資料夾裡的都不算', () async {
      final videos = Directory('$base/videos')..createSync();
      for (final name in ['REC_1.mp4', 'Rec_1.mp4', 'rec1.mp4', 'xrec_1.mp4']) {
        File('${videos.path}/$name').writeAsStringSync('x');
      }
      File('${videos.path}/sub/rec_1.mp4')
        ..createSync(recursive: true)
        ..writeAsStringSync('x');

      expect(await keeper().orphanRecordings(const {}), isEmpty);
    });

    test('orphanRecordings：rec_ 開頭但不是一般檔案（資料夾）也列出，交給後面報錯', () async {
      Directory('$base/videos/rec_5.mp4').createSync(recursive: true);

      expect(await keeper().orphanRecordings(const {}), [
        '$base/videos/rec_5.mp4',
      ]);
    });

    test('orphanRecordings：資料庫用另一個路徑寫法（捷徑）指到同一個檔，也算用到', () async {
      final k = keeper();
      final used = await k.keepRecording(picked('REC1.mp4').path);
      final alias = Link('${root.path}/alias')..createSync(base);
      final usedViaAlias = used.replaceFirst(base, alias.path);

      expect(await k.orphanRecordings({usedViaAlias}), isEmpty);
    });

    test('orphanRecordings：資料庫裡有不存在、空白的路徑不會出錯', () async {
      final k = keeper();
      final lost = await k.keepRecording(picked('REC1.mp4').path);

      expect(await k.orphanRecordings({'', '/none/rec_1.mp4', 'content://x'}), [
        lost,
      ]);
    });

    test('orphanRecordings：還沒有 videos 資料夾 → 空的', () async {
      expect(await keeper().orphanRecordings(const {}), isEmpty);
    });

    test('orphanRecordings：找不到正式資料夾 → 丟 VideoKeepException', () async {
      final k = MoveVideoKeeper(() async => throw StateError('沒有資料夾'));
      await expectLater(
        k.orphanRecordings(const {}),
        throwsA(
          isA<VideoKeepException>().having(
            (e) => e.message,
            'message',
            contains('沒有資料夾'),
          ),
        ),
      );
    });
  });

  test('舊資料是相簿位置（以前方法 3 的打包版本存的）：release 說明不刪，不出錯', () async {
    const uri =
        'content://media/picker/0/com.android.providers.media.photopicker/media/5455';
    expect(await keeper().release(uri), allOf(contains('不刪'), contains(uri)));
  });
}
