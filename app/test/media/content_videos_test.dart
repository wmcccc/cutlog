import 'package:app/media/content_videos.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cutlog/content_videos');
  const uri = 'content://media/picker/1';
  final calls = <MethodCall>[];
  late Future<Object?> Function(MethodCall) reply;
  const videos = ContentVideos();

  setUp(() {
    calls.clear();
    reply = (_) async => null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          calls.add(call);
          return reply(call);
        });
  });

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test('選片：回傳相簿位置', () async {
    reply = (_) async => uri;
    expect(await videos.pick(), uri);
    expect(calls.single.method, 'pick');
  });

  test('選字型：回傳位置、按取消是 null、錯誤原樣往上丟', () async {
    reply = (_) async => 'content://docs/f1';
    expect(await videos.pickFont(), 'content://docs/f1');
    expect(calls.single.method, 'pickFont');
    reply = (_) async => null;
    expect(await videos.pickFont(), isNull);
    reply = (_) async => throw PlatformException(code: 'BUSY', message: '忙');
    await expectLater(videos.pickFont(), throwsA(isA<PlatformException>()));
  });

  test('字型檔的顯示名稱和內容：帶著位置問原生', () async {
    reply = (c) async =>
        c.method == 'displayName' ? '手寫.ttf' : Uint8List.fromList([1, 2, 3]);
    expect(await videos.displayName('content://docs/f1'), '手寫.ttf');
    expect(await videos.readBytes('content://docs/f1'), [1, 2, 3]);
    expect(calls.map((c) => c.method), ['displayName', 'readBytes']);
    expect(calls.last.arguments, {'uri': 'content://docs/f1'});
  });

  test('讀字型檔：原生沒回傳內容丟 StateError，原生失敗丟 PlatformException', () async {
    await expectLater(
      videos.readBytes('content://x'),
      throwsA(isA<StateError>()),
    );
    reply = (_) async =>
        throw PlatformException(code: 'IOException', message: '太大');
    await expectLater(
      videos.readBytes('content://x'),
      throwsA(isA<PlatformException>()),
    );
  });

  test('選片按取消：null', () async {
    expect(await videos.pick(), isNull);
  });

  test('選片失敗：PlatformException 原樣往上丟（畫面會顯示）', () async {
    reply = (_) async => throw PlatformException(code: 'BUSY', message: '忙');
    await expectLater(videos.pick(), throwsA(isA<PlatformException>()));
  });

  test('保留、放掉權限：把位置交給原生', () async {
    await videos.take(uri);
    await videos.release(uri);
    expect(calls.map((c) => c.method), ['take', 'release']);
    expect(calls.map((c) => (c.arguments as Map)['uri']), [uri, uri]);
  });

  test('列出保留中的權限', () async {
    reply = (_) async => <Object?>[uri, 'content://b/2'];
    expect(await videos.persisted(), [uri, 'content://b/2']);
  });

  test('列權限回傳 null：丟錯，不當成「沒有」', () async {
    await expectLater(videos.persisted(), throwsA(isA<StateError>()));
  });

  test('讀大小和修改時間', () async {
    reply = (_) async => <Object?, Object?>{'size': 5000000000, 'modified': 17};
    final stat = await videos.stat(uri);
    expect(stat.size, 5000000000);
    expect(stat.modified, 17);
  });

  test('大小或時間缺少、型別不對、大小是負的：丟錯，不用預設值', () async {
    for (final bad in <Object?>[
      null,
      <Object?, Object?>{},
      <Object?, Object?>{'size': 1},
      <Object?, Object?>{'modified': 1},
      <Object?, Object?>{'size': '1', 'modified': 1},
      <Object?, Object?>{'size': -1, 'modified': 1},
    ]) {
      reply = (_) async => bad;
      await expectLater(
        videos.stat(uri),
        throwsA(isA<StateError>()),
        reason: '$bad',
      );
    }
  });

  group('讀照片 EXIF 的拍攝時間', () {
    test('把位置交給原生，回傳時間和時區', () async {
      reply = (_) async => {
        'dateTime': '2026:12:12 18:56:20',
        'offset': '+08:00',
      };
      final exif = await videos.exifTime(uri);
      expect(calls.single.method, 'exifTime');
      expect((calls.single.arguments as Map)['uri'], uri);
      expect(exif.dateTime, '2026:12:12 18:56:20');
      expect(exif.offset, '+08:00');
    });

    test('照片沒記時間：兩個都是 null，不是錯誤', () async {
      reply = (_) async => {'dateTime': null, 'offset': null};
      final exif = await videos.exifTime(uri);
      expect(exif.dateTime, isNull);
      expect(exif.offset, isNull);
    });

    test('沒有時區只有時間', () async {
      reply = (_) async => {'dateTime': '2026:12:12 18:56:20'};
      final exif = await videos.exifTime(uri);
      expect(exif.offset, isNull);
    });

    test('原生回傳的格式不對（不是 map、欄位型別錯）：丟完整錯誤', () async {
      for (final bad in <Object?>[
        null,
        'x',
        {'dateTime': 5},
        {'dateTime': 'a', 'offset': 3},
      ]) {
        reply = (_) async => bad;
        await expectLater(
          videos.exifTime(uri),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(contains(uri), contains('EXIF')),
            ),
          ),
          reason: '$bad',
        );
      }
    });

    test('原生失敗：PlatformException 原樣往上丟', () async {
      reply = (_) async => throw PlatformException(code: 'X', message: '打不開');
      await expectLater(
        videos.exifTime(uri),
        throwsA(isA<PlatformException>()),
      );
    });
  });
}
