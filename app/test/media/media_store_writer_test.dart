// 方法 2：自己寫的 MediaStore 存檔器。這裡只測 Flutter 這半邊，
// Android 端用假的代替；原生程式要在手機上驗。
import 'dart:async';
import 'dart:io';

import 'package:app/media/gallery_saver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const channel = MethodChannel('cutlog/media_store');
const location = 'Movies/cutlog/a.mp4';

final List<MethodCall> calls = [];
final List<Directory> roots = [];

/// 假的 Android 端。
void android(Future<Object?> Function(MethodCall call) handler) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) {
        calls.add(call);
        return handler(call);
      });
}

/// 在新的匯出資料夾放一支假的成品。
({GallerySaver saver, String path}) exported([String name = 'a.mp4']) {
  final root = Directory.systemTemp.createTempSync('cutlog_store_');
  roots.add(root);
  final path = '${root.path}/$name';
  File(path).writeAsStringSync('exported video');
  return (
    saver: GallerySaver(MediaStoreGalleryWriter(), exportDirectory: root.path),
    path: path,
  );
}

PlatformException nativeError(String code, {String? cleanupFailure}) =>
    PlatformException(
      code: code,
      message: 'native message $code',
      details: {
        'trace': 'at com.cutlog.app.MediaStoreSaver.save(MediaStoreSaver.kt:1)',
        'cleanupFailure': cleanupFailure,
      },
    );

Future<String> errorOf(Future<Object?> future) async {
  try {
    await future;
  } on GallerySaveException catch (e) {
    return e.message;
  }
  fail('應該要失敗');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    calls.clear();
    for (final root in roots) {
      root.deleteSync(recursive: true);
    }
    roots.clear();
  });

  group('存成功', () {
    test('M1. 只呼叫一次，路徑（含中文、空格）和相簿名稱原樣傳過去', () async {
      android((_) async => location);
      final e = exported('我的 影片 1.mp4');
      await e.saver.save(e.path);
      expect(calls.map((c) => c.method), ['saveVideo']);
      expect(calls.single.arguments, {'path': e.path, 'album': 'cutlog'});
    });

    test('M2. 拿得到相簿裡的位置，app 那份已刪', () async {
      android((_) async => location);
      final e = exported();
      final result = await e.saver.save(e.path);
      expect(result.location, location);
      expect(result.deleteFailure, isNull);
      expect(File(e.path).existsSync(), isFalse);
    });

    test('M3. 說成功但沒給位置（null 或空字串）：當失敗，檔案不刪', () async {
      for (final answer in [null, '', '  ']) {
        android((_) async => answer);
        final e = exported();
        final message = await errorOf(e.saver.save(e.path));
        expect(message, contains(e.path), reason: '回傳：$answer');
        expect(File(e.path).existsSync(), isTrue, reason: '回傳：$answer');
      }
    });
  });

  group('存失敗：app 那份保留，錯誤完整', () {
    const words = {
      'NOT_ENOUGH_SPACE': '空間不足', // M4
      'PERMISSION_DENIED': '沒有權限', // M5
      'UNSUPPORTED_VERSION': 'Android 版本太舊', // M6
      'UNEXPECTED': '未預期',
      'SOMETHING_NEW': '未預期', // M7
    };

    for (final entry in words.entries) {
      test('M4～M7, M9. ${entry.key}（相簿有清乾淨）', () async {
        android((_) async => throw nativeError(entry.key));
        final e = exported();
        final message = await errorOf(e.saver.save(e.path));
        for (final part in [
          entry.value,
          entry.key,
          'native message ${entry.key}',
          'MediaStoreSaver.kt:1',
          e.path,
        ]) {
          expect(message, contains(part));
        }
        expect(message, isNot(contains('不完整')));
        expect(File(e.path).existsSync(), isTrue);
      });
    }

    test('M8. 通道沒接上：報錯，不能當成功', () async {
      final e = exported();
      final message = await errorOf(e.saver.save(e.path));
      expect(message, contains('MissingPluginException'));
      expect(File(e.path).existsSync(), isTrue);
    });

    test('M10. 清不掉：寫入和清除兩個原因都顯示，提醒有不完整的檔案', () async {
      android(
        (_) async => throw nativeError(
          'NOT_ENOUGH_SPACE',
          cleanupFailure: 'delete boom',
        ),
      );
      final e = exported();
      final message = await errorOf(e.saver.save(e.path));
      expect(message, contains('native message NOT_ENOUGH_SPACE'));
      expect(message, contains('delete boom'));
      expect(message, contains('不完整'));
      expect(File(e.path).existsSync(), isTrue);
    });

    test('M11. Android 端還沒回應時，檔案不能先刪', () async {
      final answer = Completer<Object?>();
      android((_) => answer.future);
      final e = exported();
      final saving = e.saver.save(e.path);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(File(e.path).existsSync(), isTrue);
      answer.complete(location);
      await saving;
      expect(File(e.path).existsSync(), isFalse);
    });

    test('M13. 直接呼叫存檔器（繞過 GallerySaver）：錯誤印出來也要完整', () async {
      android(
        (_) async => throw nativeError(
          'NOT_ENOUGH_SPACE',
          cleanupFailure: 'delete boom',
        ),
      );
      final e = exported();
      try {
        await MediaStoreGalleryWriter().putVideo(e.path, album: 'cutlog');
        fail('應該要失敗');
      } on Exception catch (error) {
        expect('$error', contains('native message NOT_ENOUGH_SPACE'));
        expect('$error', contains('MediaStoreSaver.kt:1'));
        expect('$error', contains('delete boom'));
      }
    });

    test('M12. 錯誤沒附清除結果：不知道有沒有清掉，要提醒', () async {
      android(
        (_) async => throw PlatformException(code: 'ODD', message: 'odd'),
      );
      final e = exported();
      final message = await errorOf(e.saver.save(e.path));
      expect(message, contains('odd'));
      expect(message, contains('不完整'));
      expect(File(e.path).existsSync(), isTrue);
    });
  });

  group('啟動時清掉半成品', () {
    test('C1. 只清 cutlog 相簿，回傳清掉幾個', () async {
      android((_) async => 2);
      expect(await MediaStoreGalleryWriter().removeLeftovers(), 2);
      expect(calls.single.method, 'removeLeftovers');
      expect(calls.single.arguments, {'album': 'cutlog'});
    });

    test('C2. 沒有半成品：回傳 0', () async {
      android((_) async => 0);
      expect(await MediaStoreGalleryWriter().removeLeftovers(), 0);
    });

    test('C3. 清除失敗：完整錯誤往外丟', () async {
      android((_) async => throw nativeError('UNEXPECTED'));
      final message = await errorOf(
        MediaStoreGalleryWriter().removeLeftovers(),
      );
      expect(message, contains('native message UNEXPECTED'));
      expect(message, contains('MediaStoreSaver.kt:1'));
    });

    test('C4. 通道沒接上或沒回數字：報錯，不能當成清了 0 個', () async {
      var message = await errorOf(MediaStoreGalleryWriter().removeLeftovers());
      expect(message, contains('MissingPluginException'));
      android((_) async => null);
      message = await errorOf(MediaStoreGalleryWriter().removeLeftovers());
      expect(message, contains('清'));
    });
  });
}
