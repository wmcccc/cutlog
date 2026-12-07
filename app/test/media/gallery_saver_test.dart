import 'dart:async';
import 'dart:io';

import 'package:app/media/gallery_saver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gal/gal.dart';

/// 假的相簿：記錄每次呼叫；[onPut] 可以模擬成功、失敗、卡住。
class FakeGalleryWriter implements GalleryWriter {
  FakeGalleryWriter({this.onPut});

  final Future<void> Function(String path, String album)? onPut;
  final List<(String, String)> calls = [];

  @override
  Future<String?> putVideo(String path, {required String album}) async {
    calls.add((path, album));
    await onPut?.call(path, album);
    return null;
  }
}

/// 一個測試用的小世界：真的暫存資料夾 + 假的相簿。
class Harness {
  Harness({Future<void> Function(String path, String album)? onPut}) {
    root = Directory.systemTemp.createTempSync('cutlog_gallery_');
    Directory('${root.path}/src').createSync();
    original = '${root.path}/src/原片.mp4';
    File(original).writeAsStringSync('original video');
    Directory(exportDir).createSync(recursive: true);
    writer = FakeGalleryWriter(onPut: onPut);
    saver = GallerySaver(writer, exportDirectory: exportDir);
    harnesses.add(this);
  }

  late final Directory root;
  late final String original;
  late final FakeGalleryWriter writer;
  late final GallerySaver saver;

  String get exportDir => '${root.path}/out/cutlog';

  /// 在匯出資料夾放一支假的成品，回傳路徑。
  String exported(String name, {String content = 'exported video'}) {
    final path = '$exportDir/$name';
    File(path).writeAsStringSync(content);
    return path;
  }
}

final List<Harness> harnesses = [];

bool get runningAsRoot =>
    Process.runSync('id', ['-u']).stdout.toString().trim() == '0';

/// 存相簿要失敗，錯誤訊息包含 [parts]，而且相簿完全沒被呼叫。
Future<void> expectRejected(Harness h, String path, List<String> parts) async {
  try {
    await h.saver.save(path);
    fail('應該要失敗：$path');
  } on GallerySaveException catch (e) {
    for (final part in parts) {
      expect(e.message, contains(part));
    }
  }
  expect(h.writer.calls, isEmpty, reason: '不該呼叫相簿');
}

/// 存相簿要失敗，錯誤訊息包含 [parts]。
Future<GallerySaveException> expectSaveError(
  Future<void> future,
  List<String> parts,
) async {
  try {
    await future;
  } on GallerySaveException catch (e) {
    for (final part in parts) {
      expect(e.message, contains(part));
    }
    return e;
  }
  fail('應該要失敗');
}

GalException galError(GalExceptionType type) => GalException(
  type: type,
  platformException: PlatformException(
    code: type.code,
    message: 'native message ${type.code}',
    details: 'at studio.midoridesign.gal.GalPlugin.writeData(GalPlugin.java:1)',
  ),
  stackTrace: StackTrace.current,
);

void main() {
  tearDown(() {
    for (final harness in harnesses) {
      if (harness.root.existsSync()) {
        Process.runSync('chmod', ['-R', 'u+rwx', harness.root.path]);
        harness.root.deleteSync(recursive: true);
      }
    }
    harnesses.clear();
  });

  group('建立：匯出資料夾必須是乾淨的完整路徑', () {
    test('相對路徑：拒絕', () {
      expect(
        () => GallerySaver(FakeGalleryWriter(), exportDirectory: 'out/cutlog'),
        throwsArgumentError,
      );
    });

    test('結尾多一個斜線、含 .. 或 . ：拒絕', () {
      for (final dir in ['/a/cutlog/', '/a/../cutlog', '/a/./cutlog', '']) {
        expect(
          () => GallerySaver(FakeGalleryWriter(), exportDirectory: dir),
          throwsArgumentError,
          reason: dir,
        );
      }
    });
  });

  group('A. 保護原片：只收匯出資料夾第一層的檔案', () {
    test('1. 原片路徑：拒絕，原片沒被刪', () async {
      final h = Harness();
      await expectRejected(h, h.original, ['匯出資料夾', h.original]);
      expect(File(h.original).existsSync(), isTrue);
    });

    test('2. 用 .. 或 . 或 // 繞路：拒絕，原片沒被刪', () async {
      final h = Harness();
      for (final path in [
        '${h.exportDir}/../../src/原片.mp4',
        '${h.exportDir}/./a.mp4',
        '${h.exportDir}//a.mp4',
      ]) {
        h.exported('a.mp4');
        await expectRejected(h, path, [path]);
      }
      expect(File(h.original).existsSync(), isTrue);
      expect(File('${h.exportDir}/a.mp4').existsSync(), isTrue);
    });

    test('3. 匯出資料夾裡的捷徑（連結）：拒絕，連結和原片都還在', () async {
      final h = Harness();
      final link = '${h.exportDir}/link.mp4';
      Link(link).createSync(h.original);
      await expectRejected(h, link, ['連結', link]);
      expect(Link(link).existsSync(), isTrue);
      expect(File(h.original).existsSync(), isTrue);
    });

    test('4. 匯出資料夾的子資料夾：拒絕', () async {
      final h = Harness();
      Directory('${h.exportDir}/sub').createSync();
      final path = '${h.exportDir}/sub/a.mp4';
      File(path).writeAsStringSync('video');
      await expectRejected(h, path, ['匯出資料夾', path]);
      expect(File(path).existsSync(), isTrue);
    });
  });

  group('B. 路徑和檔案本身不對：不碰相簿', () {
    test('5. 空白路徑', () async {
      final h = Harness();
      await expectRejected(h, '', ['路徑']);
      await expectRejected(h, '   ', ['路徑']);
    });

    test('6. 不是完整路徑', () async {
      final h = Harness();
      await expectRejected(h, 'cutlog/a.mp4', ['cutlog/a.mp4']);
    });

    test('7. 不是小寫 .mp4：.mov、.MP4、.Mp4、沒有副檔名都拒絕', () async {
      final h = Harness();
      for (final name in ['a.mov', 'A.MP4', 'a.Mp4', 'a', 'a.mp4.mov']) {
        final path = h.exported(name);
        await expectRejected(h, path, ['.mp4', path]);
        expect(File(path).existsSync(), isTrue);
      }
    });

    test('8. 檔名只有 .mp4', () async {
      final h = Harness();
      final path = h.exported('.mp4');
      await expectRejected(h, path, ['檔名', path]);
    });

    test('8b. 點開頭的檔名（相簿會當隱藏檔）：拒絕，檔案不動', () async {
      final h = Harness();
      for (final name in ['.abc.mp4', '..abc.mp4', '.影片.mp4']) {
        final path = h.exported(name);
        await expectRejected(h, path, ['點開頭', path]);
        expect(File(path).existsSync(), isTrue);
      }
    });

    test('9. 還沒驗證完的暫存檔：拒絕，暫存檔不動', () async {
      final h = Harness();
      final path = h.exported('a.cutlog-tmp.mp4');
      await expectRejected(h, path, ['暫存檔', path]);
      expect(File(path).existsSync(), isTrue);
    });

    test('10. 檔案不存在', () async {
      final h = Harness();
      final path = '${h.exportDir}/missing.mp4';
      await expectRejected(h, path, ['不存在', path]);
    });

    test('11. 路徑其實是資料夾', () async {
      final h = Harness();
      final path = '${h.exportDir}/folder.mp4';
      Directory(path).createSync();
      await expectRejected(h, path, ['不是檔案', path]);
      expect(Directory(path).existsSync(), isTrue);
    });

    test('12. 0 位元組的檔案：拒絕，檔案不動', () async {
      final h = Harness();
      final path = h.exported('empty.mp4', content: '');
      await expectRejected(h, path, ['0 位元組', path]);
      expect(File(path).existsSync(), isTrue);
    });
  });

  group('C. 存成功', () {
    test('14. 相簿只被呼叫一次，路徑相同、相簿名稱 cutlog', () async {
      final h = Harness();
      final path = h.exported('a.mp4');
      await h.saver.save(path);
      expect(h.writer.calls, [(path, 'cutlog')]);
      expect(GallerySaver.album, 'cutlog');
    });

    test('15. 中文、空格的檔名原樣傳過去', () async {
      final h = Harness();
      final path = h.exported('我的 影片.mp4');
      await h.saver.save(path);
      expect(h.writer.calls, [(path, 'cutlog')]);
      expect(File(path).existsSync(), isFalse);
    });

    test('16. 存完 app 那份已刪掉，沒有刪除失敗', () async {
      final h = Harness();
      final path = h.exported('a.mp4');
      final result = await h.saver.save(path);
      expect(File(path).existsSync(), isFalse);
      expect(result.deleteFailure, isNull);
    });

    test('17. 同資料夾的其他檔案都沒被動到', () async {
      final h = Harness();
      final path = h.exported('a.mp4');
      final others = [
        h.exported('b.mp4'),
        h.exported('c.cutlog-tmp.mp4'),
        h.exported('notes.txt'),
      ];
      await h.saver.save(path);
      for (final other in others) {
        expect(File(other).existsSync(), isTrue, reason: other);
      }
      expect(File(h.original).existsSync(), isTrue);
    });

    test('18. 相簿還在寫的時候，檔案還在；說成功之後才刪', () async {
      final writing = Completer<void>();
      late String path;
      final existsWhileWriting = <bool>[];
      final h = Harness(
        onPut: (p, _) async {
          existsWhileWriting.add(File(p).existsSync());
          await writing.future;
          existsWhileWriting.add(File(p).existsSync());
        },
      );
      path = h.exported('a.mp4');
      final saving = h.saver.save(path);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(File(path).existsSync(), isTrue);
      writing.complete();
      await saving;
      expect(existsWhileWriting, [true, true]);
      expect(File(path).existsSync(), isFalse);
    });

    test('19. 存成功但刪不掉：不算失敗，附完整原因', () async {
      late Harness h;
      h = Harness(
        onPut: (_, _) async {
          // 資料夾變唯讀，裡面的檔案就刪不掉
          Process.runSync('chmod', ['u-w', h.exportDir]);
        },
      );
      final path = h.exported('a.mp4');
      final result = await h.saver.save(path);
      expect(result.deleteFailure, isNotNull);
      expect(result.deleteFailure, contains(path));
      expect(result.deleteFailure, contains('Permission denied'));
      expect(File(path).existsSync(), isTrue);
    }, skip: runningAsRoot ? 'root 不受唯讀限制' : false);

    test('20. 存成功但刪之前檔案已不見：不算失敗，附原因', () async {
      final h = Harness(onPut: (p, _) async => File(p).deleteSync());
      final path = h.exported('a.mp4');
      final result = await h.saver.save(path);
      expect(result.deleteFailure, isNotNull);
      expect(result.deleteFailure, contains(path));
    });
  });

  group('D. 存失敗：app 那份還在、大小不變，錯誤完整', () {
    const typeWords = {
      GalExceptionType.permissionDenied: '沒有權限',
      GalExceptionType.notEnoughSpace: '空間不足',
      GalExceptionType.notSupportedFormat: '格式不支援',
      GalExceptionType.unexpected: '未預期',
    };

    for (final entry in typeWords.entries) {
      test('21～24, 26, 27. ${entry.key.name}：說明、代碼、原文、追蹤、保留路徑、提醒壞檔', () async {
        final h = Harness(onPut: (_, _) async => throw galError(entry.key));
        final path = h.exported('a.mp4');
        final size = File(path).lengthSync();
        await expectSaveError(h.saver.save(path), [
          entry.value,
          entry.key.code,
          'native message ${entry.key.code}',
          'GalPlugin.java:1',
          path,
          '不完整',
        ]);
        expect(File(path).existsSync(), isTrue);
        expect(File(path).lengthSync(), size);
      });
    }

    test('25. gal 沒分類到的例外：一樣接住，原文保留，檔案還在', () async {
      for (final error in [
        Exception('weird boom'),
        PlatformException(code: 'ODD', message: 'odd message'),
      ]) {
        final h = Harness(onPut: (_, _) async => throw error);
        final path = h.exported('a.mp4');
        await expectSaveError(h.saver.save(path), [
          error is PlatformException ? 'odd message' : 'weird boom',
          path,
          '不完整',
        ]);
        expect(File(path).existsSync(), isTrue);
      }
    });
  });

  group('E. 重複呼叫', () {
    test('28. 正在存時又叫一次：第二次回「正在存」，相簿只被呼叫一次', () async {
      final writing = Completer<void>();
      final h = Harness(onPut: (_, _) => writing.future);
      final path = h.exported('a.mp4');
      final first = h.saver.save(path);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await expectSaveError(h.saver.save(path), ['正在存']);
      writing.complete();
      await first;
      expect(h.writer.calls, hasLength(1));
      expect(File(path).existsSync(), isFalse);
    });

    test('29. 失敗之後可以重試', () async {
      var attempts = 0;
      final h = Harness(
        onPut: (_, _) async {
          attempts++;
          if (attempts == 1) throw galError(GalExceptionType.unexpected);
        },
      );
      final path = h.exported('a.mp4');
      await expectSaveError(h.saver.save(path), ['未預期']);
      final result = await h.saver.save(path);
      expect(result.deleteFailure, isNull);
      expect(h.writer.calls, hasLength(2));
      expect(File(path).existsSync(), isFalse);
    });

    test('30. 成功後同一支再存：回「不存在」，相簿不會多一支', () async {
      final h = Harness();
      final path = h.exported('a.mp4');
      await h.saver.save(path);
      await expectSaveError(h.saver.save(path), ['不存在']);
      expect(h.writer.calls, hasLength(1));
    });

    test('31. 存完 A 再存 B：兩支都正常', () async {
      final h = Harness();
      final a = h.exported('a.mp4');
      final b = h.exported('b.mp4');
      await h.saver.save(a);
      await h.saver.save(b);
      expect(h.writer.calls, [(a, 'cutlog'), (b, 'cutlog')]);
      expect(File(a).existsSync(), isFalse);
      expect(File(b).existsSync(), isFalse);
    });
  });

  group('F. 32. 啟動時列出還沒進相簿的成品（只列，不刪）', () {
    test('只列第一層的小寫 .mp4 成品，照檔名排序，什麼都不刪', () async {
      final h = Harness();
      final a = h.exported('a.mp4');
      final b = h.exported('b.mp4');
      final ignored = [
        h.exported('c.cutlog-tmp.mp4'),
        h.exported('D.MP4'),
        h.exported('notes.txt'),
        h.exported('.hidden.mp4'),
      ];
      Directory('${h.exportDir}/sub').createSync();
      File('${h.exportDir}/sub/e.mp4').writeAsStringSync('video');
      Link('${h.exportDir}/link.mp4').createSync(h.original);

      final list = await GallerySaver.listUnsaved(Directory(h.exportDir));

      expect(list, [a, b]);
      for (final path in [a, b, ...ignored, h.original]) {
        expect(File(path).existsSync(), isTrue, reason: path);
      }
      expect(h.writer.calls, isEmpty);
    });

    test('資料夾不存在：回空清單，不報錯', () async {
      final h = Harness();
      final list = await GallerySaver.listUnsaved(
        Directory('${h.root.path}/nope'),
      );
      expect(list, isEmpty);
    });
  });
}
