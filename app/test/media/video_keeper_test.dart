import 'dart:io';

import 'package:app/media/app_directory.dart';
import 'package:app/media/video_keeper.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_content_videos.dart';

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

  group('方法 2：不搬', () {
    test('原路徑照用，檔案不動；release 不刪；沒有殘留清單', () async {
      const k = CacheVideoKeeper();
      final source = picked('a.mp4');

      expect(await k.keep(source.path), source.path);
      expect(await k.release(source.path), isNull);
      expect(source.existsSync(), isTrue);
      expect(await k.leftovers(null), isEmpty);
    });
  });

  group('用名稱選方法', () {
    Future<String> dir() async => base;

    test('move、cache', () {
      expect(videoKeeperFor('move', dir), isA<MoveVideoKeeper>());
      expect(videoKeeperFor('cache', dir), isA<CacheVideoKeeper>());
    });

    test('打錯字 → 丟錯，不用預設值', () {
      expect(() => videoKeeperFor('mvoe', dir), throwsArgumentError);
    });
  });

  group('R4：正式資料夾', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('cutlog/media_store');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('方法 1：用 path_provider 給的', () async {
      final find = appDirectoryFor(
        'path_provider',
        pathProvider: () async => '/p',
      );
      expect(await find(), '/p');
    });

    test('方法 2：叫原生的 filesDir', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return '/data/files';
      });

      expect(await appDirectoryFor('channel')(), '/data/files');
      expect(calls, ['filesDir']);
    });

    test('方法 2 回傳空的或不是絕對路徑 → 丟錯', () async {
      for (final bad in [null, '', 'files']) {
        messenger.setMockMethodCallHandler(channel, (call) async => bad);
        await expectLater(appDirectoryFor('channel')(), throwsStateError);
      }
    });

    test('打錯字 → 丟錯', () {
      expect(() => appDirectoryFor('chanel'), throwsArgumentError);
    });
  });

  group('方法 3：記住相簿位置', () {
    const uri = 'content://media/picker/1';
    late FakeContentVideos videos;
    late ContentUriVideoKeeper keeper;

    setUp(() {
      videos = FakeContentVideos();
      keeper = ContentUriVideoKeeper(videos);
    });

    test('收下：保留讀取權限，位置不變', () async {
      expect(await keeper.keep(uri), uri);
      expect(videos.held, {uri});
    });

    test('保留權限失敗：完整錯誤', () async {
      videos.error = PlatformException(code: 'DENIED', message: '不給');
      await expectLater(
        keeper.keep(uri),
        throwsA(
          isA<VideoKeepException>()
              .having((e) => e.message, 'message', contains(uri))
              .having((e) => e.message, 'message', contains('不給')),
        ),
      );
    });

    test('拿到的不是相簿位置：錯誤，不叫原生', () async {
      await expectLater(
        keeper.keep('/a.mp4'),
        throwsA(isA<VideoKeepException>()),
      );
      expect(videos.held, isEmpty);
    });

    test('放掉：釋放權限', () async {
      videos.held.add(uri);
      expect(await keeper.release(uri), isNull);
      expect(videos.held, isEmpty);
    });

    test('放掉失敗：回傳完整錯誤', () async {
      videos.error = PlatformException(code: 'X', message: '壞了');
      expect(await keeper.release(uri), allOf(contains(uri), contains('壞了')));
    });

    test('舊資料是一般路徑（換方法打包）：說明沒有處理，不叫原生', () async {
      expect(await keeper.release('/a.mp4'), contains('/a.mp4'));
      expect(videos.released, isEmpty);
    });

    test('列出沒用到的權限（只列，不放掉），照順序', () async {
      videos.held.addAll(['content://c/3', uri, 'content://b/2']);
      expect(await keeper.leftovers(uri), ['content://b/2', 'content://c/3']);
      expect(videos.released, isEmpty);
    });

    test('用名稱 uri 選到方法 3', () {
      expect(
        videoKeeperFor('uri', () async => base),
        isA<ContentUriVideoKeeper>(),
      );
    });
  });
}
