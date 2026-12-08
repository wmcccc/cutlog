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

  TempThumbStore temp() => TempThumbStore(() async => base);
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
  group('方法 1：暫存區', () {
    test('1. 資料夾放在 base/thumbs 底下，沒有快取', () async {
      final env = Env();
      final place = await env.temp().open(env.video.path);
      expect(place.directory, startsWith('${env.base}/thumbs/'));
      expect(place.coarse, isNull);
      expect(place.fine, isNull);
      expect(place.warnings, isEmpty);
    });

    test('2. 每次給不同的資料夾（舊工作不會寫到新影片的資料夾）', () async {
      final env = Env();
      final store = env.temp();
      final a = await store.open(env.video.path);
      final b = await store.open(env.video.path);
      expect(a.directory, isNot(b.directory));
    });

    test('3. discard 刪掉那一份，另一份留著', () async {
      final env = Env();
      final store = env.temp();
      final a = await store.open(env.video.path);
      final b = await store.open(env.video.path);
      env.write(a);
      env.write(b);
      expect(await store.discard(a), isNull);
      expect(Directory(a.directory).existsSync(), isFalse);
      expect(Directory(b.directory).existsSync(), isTrue);
    });

    test('4. discard 沒建過的資料夾不算錯', () async {
      final env = Env();
      final store = env.temp();
      expect(await store.discard(await store.open(env.video.path)), isNull);
    });

    test('5. 第一次 open 清掉上次開 app 留下的，之後不再清', () async {
      final env = Env();
      final old = File('${env.base}/thumbs/old/x.jpg')
        ..createSync(recursive: true);
      final store = env.temp();
      final a = await store.open(env.video.path);
      expect(old.existsSync(), isFalse);
      env.write(a);
      await store.open(env.video.path);
      expect(Directory(a.directory).existsSync(), isTrue);
    });

    test('6. 清不掉上次的：照樣能用，警告裡有完整路徑', () async {
      final env = Env();
      File('${env.base}/thumbs/old/x.jpg').createSync(recursive: true);
      Process.runSync('chmod', ['500', '${env.base}/thumbs/old']);
      addTearDown(
        () => Process.runSync('chmod', ['700', '${env.base}/thumbs/old']),
      );
      final place = await env.temp().open(env.video.path);
      expect(place.warnings.single, contains('${env.base}/thumbs'));
    });

    test('7. 找不到暫存資料夾（系統丟例外）：完整錯誤', () async {
      final env = Env();
      final store = TempThumbStore(() async => throw StateError('no dir'));
      await expectLater(store.open(env.video.path), storeError('no dir'));
    });

    test('8. markComplete 什麼都不寫（重開 app 本來就重做）', () async {
      final env = Env();
      final store = env.temp();
      final place = await env.complete(store);
      expect(File('${place.directory}/done.json').existsSync(), isFalse);
    });
  });

  group('方法 2：正式資料夾 + 完成標記', () {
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

    test('16. 換另一支影片：舊的子資料夾和多出來的檔案都刪掉', () async {
      final env = Env();
      final first = await env.complete(env.cached());
      final stray = File('${env.base}/thumbs/stray.txt')..writeAsStringSync('');
      final other = File('${env.root.path}/b.mp4')..writeAsStringSync('b');
      await env.cached().open(other.path);
      expect(Directory(first.directory).existsSync(), isFalse);
      expect(stray.existsSync(), isFalse);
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

    test('21. discard 不刪（下一支影片 open 時才清）', () async {
      final env = Env();
      final store = env.cached();
      final place = await env.complete(store);
      expect(await store.discard(place), isNull);
      expect(Directory(place.directory).existsSync(), isTrue);
    });

    test('22. 清不掉舊影片的縮圖：照樣能用，有警告', () async {
      final env = Env();
      final first = await env.complete(env.cached());
      Process.runSync('chmod', ['500', '${first.directory}/fine']);
      addTearDown(
        () => Process.runSync('chmod', ['700', '${first.directory}/fine']),
      );
      final other = File('${env.root.path}/b.mp4')..writeAsStringSync('b');
      final place = await env.cached().open(other.path);
      expect(place.warnings.single, contains(first.directory));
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

  group('方法 2：相簿位置（content URI）', () {
    const uri = 'content://media/picker/1';
    var stat = const ContentStat(size: 10, modified: 20);

    setUp(() => stat = const ContentStat(size: 10, modified: 20));

    CachedThumbStore store(Env env) =>
        CachedThumbStore(() async => env.base, contentStat: (_) async => stat);

    Future<ThumbPlace> completeUri(Env env) async {
      final place = await store(env).open(uri);
      final (c, f) = env.write(place);
      await store(env).markComplete(place, coarse: c, fine: f);
      return place;
    }

    test('同一支再開：直接用做好的', () async {
      final env = Env();
      final first = await completeUri(env);
      final again = await store(env).open(uri);
      expect(again.directory, first.directory);
      expect(again.coarse, isNotNull);
      expect(again.warnings, isEmpty);
    });

    test('原片被修剪過（大小或時間變了）：重做', () async {
      for (final changed in const [
        ContentStat(size: 11, modified: 20),
        ContentStat(size: 10, modified: 21),
      ]) {
        final env = Env();
        stat = const ContentStat(size: 10, modified: 20);
        await completeUri(env);
        stat = changed;
        expect((await store(env).open(uri)).coarse, isNull);
      }
    });

    test('讀不到（權限沒了、刪掉了）：完整錯誤，舊縮圖不動', () async {
      final env = Env();
      final first = await completeUri(env);
      final broken = CachedThumbStore(
        () async => env.base,
        contentStat: (_) async => throw StateError('沒權限'),
      );
      await expectLater(broken.open(uri), storeError('沒權限'));
      expect(File('${first.directory}/done.json').existsSync(), isTrue);
    });

    test('沒有接上讀取方法：完整錯誤', () async {
      final env = Env();
      await expectLater(env.cached().open(uri), storeError(uri));
    });

    test('方法 1（暫存區）本來就不看影片檔', () async {
      final env = Env();
      expect((await env.temp().open(uri)).directory, isNotEmpty);
    });
  });

  group('切換方法', () {
    test('31. temp、cached 各給對的類別；打錯字直接丟錯，不用預設', () {
      Future<String> temp() async => '/t';
      Future<String> support() async => '/s';
      ThumbStore make(String m) =>
          thumbStoreFor(m, temp: temp, support: support);
      expect(make('temp'), isA<TempThumbStore>());
      expect(make('cached'), isA<CachedThumbStore>());
      expect(() => make('cache'), throwsArgumentError);
      expect(() => make(''), throwsArgumentError);
    });
  });
}
