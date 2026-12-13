import 'dart:convert';
import 'dart:io';

import 'package:app/logic/thumb_index.dart';
import 'package:app/media/content_videos.dart';
import 'package:app/media/thumb_store.dart';
import 'package:app/media/thumbnailer.dart';
import 'package:flutter_test/flutter_test.dart';

class Env {
  Env() {
    root = Directory.systemTemp.createTempSync('cutlog_store_test_');
    video = File('${root.path}/影片 1.mp4')..writeAsStringSync('video');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
  }

  late final Directory root;
  late final File video;

  String get base => '${root.path}/base';

  CachedThumbStore cached() => CachedThumbStore(() async => base);

  /// 在 [place] 裡寫出假縮圖。
  (ThumbSet, ThumbSet) write(ThumbPlace place, {int coarse = 2, int fine = 3}) {
    ThumbSet make(ThumbStage stage, String sub, int n) {
      Directory('${place.directory}/$sub').createSync(recursive: true);
      return ThumbSet(
        stage: stage,
        files: [
          for (var i = 0; i < n; i++)
            (File(
              '${place.directory}/$sub/$i.jpg',
            )..writeAsStringSync('j')).path,
        ],
      );
    }

    return (
      make(ThumbStage.coarse, 'coarse', coarse),
      make(ThumbStage.fine, 'fine', fine),
    );
  }

  /// 做完整的一份並寫上完成標記。
  Future<ThumbPlace> complete(ThumbStore store) async {
    final place = await store.open(video.path);
    final (c, f) = write(place);
    await store.markComplete(place, coarse: c, fine: f);
    return place;
  }
}

Matcher storeError(String keyword) => throwsA(
  isA<ThumbStoreException>().having(
    (e) => e.message,
    'message',
    contains(keyword),
  ),
);

void main() {
  group('相簿位置的影片身分（113）', () {
    const uri = 'content://media/picker/1';

    CachedThumbStore store(Env env, Map<String, ContentStat> stats) =>
        CachedThumbStore(
          () async => env.base,
          contentStat: (u) async {
            final stat = stats[u];
            if (stat == null) throw StateError('打不開 $u');
            return stat;
          },
        );

    test('做完後再開：直接用舊的；大小或時間變了就重做', () async {
      final env = Env();
      final stats = {uri: const ContentStat(size: 5000000000, modified: 17)};
      final s = store(env, stats);
      final place = await s.open(uri);
      final (c, f) = env.write(place);
      await s.markComplete(place, coarse: c, fine: f);

      expect((await s.open(uri)).coarse, isNotNull);

      stats[uri] = const ContentStat(size: 5000000000, modified: 18);
      expect((await s.open(uri)).coarse, isNull);
    });

    test('讀不到原片：完整錯誤含相簿位置，舊的縮圖不動', () async {
      final env = Env();
      final old = await env.complete(env.cached());

      await expectLater(store(env, {}).open(uri), storeError(uri));

      expect(Directory(old.directory).existsSync(), isTrue);
    });

    test('沒給讀相簿的方法：丟錯，不當成一般路徑', () async {
      final env = Env();
      await expectLater(env.cached().open(uri), storeError(uri));
    });
  });

  group('方法 2：正式資料夾 + 完成標記', () {
    test('10. 找不到正式資料夾（系統丟例外）：完整錯誤', () async {
      final env = Env();
      final store = CachedThumbStore(() async => throw StateError('no dir'));
      await expectLater(store.open(env.video.path), storeError('no dir'));
    });

    test('11. 第一次：沒有快取', () async {
      final env = Env();
      final place = await env.cached().open(env.video.path);
      expect(place.directory, startsWith('${env.base}/thumbs/'));
      expect(place.coarse, isNull);
      expect(place.fine, isNull);
    });

    test('12. 做完標記後，重開 app 直接拿到兩段', () async {
      final env = Env();
      final first = await env.complete(env.cached());
      final again = await env.cached().open(env.video.path);
      expect(again.directory, first.directory);
      expect(again.coarse!.stage, ThumbStage.coarse);
      expect(again.coarse!.files, [
        '${first.directory}/coarse/0.jpg',
        '${first.directory}/coarse/1.jpg',
      ]);
      expect(again.fine!.stage, ThumbStage.fine);
      expect(again.fine!.files, hasLength(3));
      expect(again.warnings, isEmpty);
    });

    test('13. 只做一半（沒有標記）：清掉重做，不算警告', () async {
      final env = Env();
      final first = await env.cached().open(env.video.path);
      env.write(first);
      final again = await env.cached().open(env.video.path);
      expect(again.coarse, isNull);
      expect(again.warnings, isEmpty);
      expect(Directory('${again.directory}/coarse').existsSync(), isFalse);
    });

    test('14. 同路徑但大小不同：當成別支影片', () async {
      final env = Env();
      final first = await env.complete(env.cached());
      env.video.writeAsStringSync('video, longer');
      final again = await env.cached().open(env.video.path);
      expect(again.coarse, isNull);
      expect(again.directory, isNot(first.directory));
      expect(Directory(first.directory).existsSync(), isFalse);
    });

    test('15. 同路徑同大小但修改時間不同：重做', () async {
      final env = Env();
      await env.complete(env.cached());
      env.video.setLastModifiedSync(DateTime(2020));
      expect((await env.cached().open(env.video.path)).coarse, isNull);
    });

    test('16. 開另一支影片：前一支的留著', () async {
      final env = Env();
      final first = await env.complete(env.cached());
      final other = File('${env.root.path}/b.mp4')..writeAsStringSync('b');
      await env.cached().open(other.path);
      expect(Directory(first.directory).existsSync(), isTrue);
      expect((await env.cached().open(env.video.path)).fine, isNotNull);
    });

    test('16b. 同一支影片被換過檔案：舊版本的縮圖刪掉', () async {
      final env = Env();
      final first = await env.complete(env.cached());
      env.video.writeAsStringSync('another video');
      await env.cached().open(env.video.path);
      expect(Directory(first.directory).existsSync(), isFalse);
    });

    test('17. 影片檔不見：完整錯誤，舊縮圖不動', () async {
      final env = Env();
      final first = await env.complete(env.cached());
      await expectLater(
        env.cached().open('${env.root.path}/沒有.mp4'),
        storeError('沒有.mp4'),
      );
      expect(Directory(first.directory).existsSync(), isTrue);
    });

    test('18. 標記檔被改壞：重做，並警告', () async {
      for (final bad in [
        'not json',
        '[]',
        '{}',
        '{"path":1,"size":"x","modified":null,"coarse":[],"fine":[]}',
      ]) {
        final env = Env();
        final first = await env.complete(env.cached());
        File('${first.directory}/done.json').writeAsStringSync(bad);
        final again = await env.cached().open(env.video.path);
        expect(again.coarse, isNull, reason: bad);
        expect(again.warnings.single, contains('done.json'), reason: bad);
      }
    });

    test('19. 標記列的檔名被改：空清單、跑出資料夾、不是字串都重做', () async {
      for (final bad in [
        <Object>[],
        <Object>['../0.jpg'],
        <Object>['/etc/passwd'],
        <Object>[''],
        <Object>[3],
      ]) {
        final env = Env();
        final first = await env.complete(env.cached());
        final marker = File('${first.directory}/done.json');
        final json = jsonDecode(marker.readAsStringSync()) as Map;
        json['coarse'] = bad;
        marker.writeAsStringSync(jsonEncode(json));
        final again = await env.cached().open(env.video.path);
        expect(again.coarse, isNull, reason: '$bad');
        expect(again.warnings, isNotEmpty, reason: '$bad');
      }
    });

    test('20. 有標記但縮圖被刪或變成 0 位元組：重做，警告指出哪個檔', () async {
      for (final damage in <void Function(File)>[
        (f) => f.deleteSync(),
        (f) => f.writeAsStringSync(''),
      ]) {
        final env = Env();
        final first = await env.complete(env.cached());
        damage(File('${first.directory}/fine/1.jpg'));
        final again = await env.cached().open(env.video.path);
        expect(again.fine, isNull);
        expect(again.warnings.single, contains('1.jpg'));
      }
    });

    test('21. 整理：用得到的留著，沒用到的、做一半的、多出來的檔案刪掉', () async {
      final env = Env();
      final used = await env.complete(env.cached());
      final other = File('${env.root.path}/b.mp4')..writeAsStringSync('b');
      final unused = await env.cached().open(other.path);
      final (c, f) = env.write(unused);
      await env.cached().markComplete(unused, coarse: c, fine: f);
      final half = Directory('${env.base}/thumbs/half/coarse')
        ..createSync(recursive: true);
      final stray = File('${env.base}/thumbs/stray.txt')..writeAsStringSync('');

      expect(await env.cached().prune({env.video.path}), isEmpty);
      expect(Directory(used.directory).existsSync(), isTrue);
      expect(Directory(unused.directory).existsSync(), isFalse);
      expect(half.parent.existsSync(), isFalse);
      expect(stray.existsSync(), isFalse);
    });

    test('21b. 整理：什麼都沒用到就全刪；還沒有資料夾也沒事', () async {
      final env = Env();
      expect(await env.cached().prune(const {}), isEmpty);
      final place = await env.complete(env.cached());
      expect(await env.cached().prune(const {}), isEmpty);
      expect(Directory(place.directory).existsSync(), isFalse);
    });

    test('22. 整理時刪不掉：回傳完整錯誤，不丟例外', () async {
      final env = Env();
      final first = await env.complete(env.cached());
      Process.runSync('chmod', ['500', '${first.directory}/fine']);
      addTearDown(
        () => Process.runSync('chmod', ['700', '${first.directory}/fine']),
      );
      final problems = await env.cached().prune(const {});
      expect(problems.single, contains(first.directory));
    });

    test('23. 寫不了標記：完整錯誤', () async {
      final env = Env();
      final store = env.cached();
      final place = await store.open(env.video.path);
      final (c, f) = env.write(place);
      Process.runSync('chmod', ['500', place.directory]);
      addTearDown(() => Process.runSync('chmod', ['700', place.directory]));
      await expectLater(
        store.markComplete(place, coarse: c, fine: f),
        storeError(place.directory),
      );
    });

    test('24. 做縮圖途中影片被換掉：標記用開始時的資料，下次重做', () async {
      final env = Env();
      final store = env.cached();
      final place = await store.open(env.video.path);
      env.video.writeAsStringSync('changed while working');
      final (c, f) = env.write(place);
      await store.markComplete(place, coarse: c, fine: f);
      expect((await env.cached().open(env.video.path)).coarse, isNull);
    });

    test('25. 建不了資料夾（base 是一個檔案）：完整錯誤', () async {
      final env = Env();
      File(env.base).writeAsStringSync('x');
      await expectLater(
        env.cached().open(env.video.path),
        storeError(env.base),
      );
    });
  });

  test('相簿位置（content URI，沒採用）：讀不到影片檔，完整錯誤，舊縮圖不動', () async {
    const uri = 'content://media/picker/1';
    final env = Env();
    final first = await env.complete(env.cached());
    await expectLater(env.cached().open(uri), storeError(uri));
    expect(File('${first.directory}/done.json').existsSync(), isTrue);
  });
}
