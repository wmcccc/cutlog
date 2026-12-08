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

      final kept = await keeper().keep(source.path);

      expect(kept, startsWith('$base/videos/'));
      expect(kept, endsWith('.mp4'));
      expect(File(kept).readAsStringSync(), 'abc');
      expect(source.existsSync(), isFalse);
    });

    test('同名的兩支各有各的新檔名，不覆蓋', () async {
      final k = keeper();
      final first = await k.keep(picked('a.mp4', '1').path);
      final second = await k.keep(picked('a.mp4', '2').path);

      expect(first, isNot(second));
      expect(File(first).readAsStringSync(), '1');
      expect(File(second).readAsStringSync(), '2');
    });

    test('時間相同、檔名已存在也不覆蓋', () async {
      final k = MoveVideoKeeper(() async => base, now: () => DateTime(2026));
      final first = await k.keep(picked('a.mp4', '1').path);
      final other = MoveVideoKeeper(
        () async => base,
        now: () => DateTime(2026),
      );
      final second = await other.keep(picked('b.mp4', '2').path);

      expect(second, isNot(first));
      expect(File(first).readAsStringSync(), '1');
    });

    test('中文、空白的路徑；沒有副檔名', () async {
      Directory('$cache/我的 資料').createSync();
      final a = picked('我的 資料/影 片.MOV');
      final b = picked('noext');

      expect(await keeper().keep(a.path), endsWith('.MOV'));
      final kept = await keeper().keep(b.path);
      expect(kept.split('/').last, isNot(contains('.')));
    });

    test('來源不存在 → 完整錯誤含路徑', () async {
      await expectLater(
        keeper().keep('$cache/none.mp4'),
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
        keeper().keep(source.path),
        throwsA(isA<VideoKeepException>()),
      );
      expect(source.existsSync(), isTrue);
    });

    test('找不到正式資料夾 → 錯誤', () async {
      final k = MoveVideoKeeper(() async => throw StateError('沒有資料夾'));
      await expectLater(
        k.keep(picked('a.mp4').path),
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
      final kept = await k.keep(picked('a.mp4').path);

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
      final used = await k.keep(picked('a.mp4').path);
      final unused = await k.keep(picked('b.mp4').path);

      expect(await k.leftovers(used), [unused]);
      expect(await k.leftovers(null), unorderedEquals([used, unused]));
      expect(File(unused).existsSync(), isTrue);
    });

    test('還沒有 videos 資料夾 → 沒有殘留', () async {
      expect(await keeper().leftovers(null), isEmpty);
    });
  });

  test('舊資料是相簿位置（以前方法 3 的打包版本存的）：release 說明不刪，不出錯', () async {
    const uri =
        'content://media/picker/0/com.android.providers.media.photopicker/media/5455';
    expect(await keeper().release(uri), allOf(contains('不刪'), contains(uri)));
  });
}
