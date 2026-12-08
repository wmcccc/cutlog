import 'dart:async';
import 'dart:io';

import 'package:app/logic/thumb_index.dart';
import 'package:app/media/media_runner.dart';
import 'package:app/media/thumbnailer.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_media_runner.dart';

/// 假 FFmpeg 的預設行為：照輸出檔名寫出圖檔。第二段寫 [fineCount] 張。
Future<MediaResult> writeOutputs(
  List<String> args, {
  int fineCount = 72,
}) async {
  final out = args.last;
  if (out.contains('%04d')) {
    for (var i = 1; i <= fineCount; i++) {
      File(out.replaceFirst('%04d', i.toString().padLeft(4, '0')))
          .writeAsStringSync('jpg $i');
    }
  } else {
    File(out).writeAsStringSync('jpg');
  }
  return okResult(args);
}

bool isFine(List<String> args) => args.last.contains('%04d');

/// 等到 [condition] 成立（檔案操作是真的，要等它跑完）；超過 5 秒算失敗。
Future<void> waitFor(bool Function() condition) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 5)) {
      throw StateError('等了 5 秒條件還不成立');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

class Harness {
  Harness({FfmpegScript? ffmpeg}) {
    root = Directory.systemTemp.createTempSync('cutlog_thumb_test_');
    dir = '${root.path}/thumbs';
    runner = FakeMediaRunner(
      onFfmpeg: ffmpeg ?? (args, _) => writeOutputs(args),
      onProbe: (args) => throw StateError('不該呼叫 ffprobe'),
    );
    thumbnailer = Thumbnailer(runner);
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
  }

  late final Directory root;
  late final String dir;
  late final FakeMediaRunner runner;
  late final Thumbnailer thumbnailer;

  ThumbJob start({
    String video = '/sdcard/影片 1.mp4',
    Duration length = const Duration(milliseconds: 14378),
  }) =>
      thumbnailer.start(videoPath: video, videoLength: length, directory: dir);

  List<List<String>> get coarseCalls =>
      runner.ffmpegCalls.where((a) => !isFine(a)).toList();
  List<List<String>> get fineCalls => runner.ffmpegCalls.where(isFine).toList();

  List<String> namesIn(String sub) {
    final d = Directory('$dir/$sub');
    if (!d.existsSync()) return [];
    return d.listSync().map((e) => e.uri.pathSegments.last).toList()..sort();
  }
}

void main() {
  pauseTests();

  group('A. FFmpeg 指令', () {
    test('1. 第一段：每 4 秒一個指令，先跳到該秒再讀，只抽 1 張、高 480', () async {
      final h = Harness();
      final job = h.start();
      await job.coarse;
      await job.fine;

      expect(h.coarseCalls, hasLength(4));
      expect(h.coarseCalls.first, [
        '-ss',
        '0',
        '-i',
        '/sdcard/影片 1.mp4',
        '-frames:v',
        '1',
        '-vf',
        'scale=-2:480',
        '-q:v',
        '4',
        '${h.dir}/coarse.part/c_0000.jpg',
      ]);
      expect(h.coarseCalls.map((a) => (a[1], a.last.split('/').last)).toSet(), {
        ('0', 'c_0000.jpg'),
        ('4', 'c_0001.jpg'),
        ('8', 'c_0002.jpg'),
        ('12', 'c_0003.jpg'),
      });
    });

    test('2. 第二段：整支影片每秒 5 張、高 480，檔名照順序編號', () async {
      final h = Harness();
      final job = h.start();
      await job.coarse;
      await job.fine;

      expect(h.fineCalls, [
        [
          '-i',
          '/sdcard/影片 1.mp4',
          '-vf',
          'fps=5,scale=-2:480',
          '-q:v',
          '4',
          '${h.dir}/fine.part/f_%04d.jpg',
        ],
      ]);
    });

    test('3. 直拍不另外轉方向（FFmpeg 會自己轉正），指令裡沒有 transpose／rotate', () async {
      final h = Harness();
      final job = h.start();
      await job.coarse;
      await job.fine;
      final all = h.runner.ffmpegCalls.expand((a) => a).join(' ');
      expect(all, isNot(contains('transpose')));
      expect(all, isNot(contains('rotate')));
    });

    test('4. 路徑有中文、空白：原封不動當成一個參數', () async {
      final h = Harness();
      final job = h.start(video: '/sdcard/我的 影片/a b.mp4');
      await job.coarse;
      await job.fine;
      for (final call in h.runner.ffmpegCalls) {
        expect(call, contains('/sdcard/我的 影片/a b.mp4'));
      }
    });

    test('5. 145 秒的影片：第一段 37 個指令，最多同時跑 4 個', () async {
      var running = 0;
      var maxRunning = 0;
      final h = Harness(
        ffmpeg: (args, _) async {
          running++;
          if (running > maxRunning) maxRunning = running;
          await Future<void>.delayed(const Duration(milliseconds: 1));
          running--;
          return writeOutputs(args, fineCount: 725);
        },
      );
      final job = h.start(length: const Duration(seconds: 145));
      final coarse = await job.coarse;
      await job.fine;

      expect(h.coarseCalls, hasLength(37));
      expect(maxRunning, 4);
      expect(coarse.files, hasLength(37));
    });

    test('6. 第二段等第一段全部結束才開始', () async {
      final gates = <Completer<void>>[];
      final h = Harness(
        ffmpeg: (args, _) async {
          if (!isFine(args)) {
            final gate = Completer<void>();
            gates.add(gate);
            await gate.future;
          }
          return writeOutputs(args);
        },
      );
      final job = h.start();
      await waitFor(() => gates.length == 4);
      for (final g in gates.take(3)) {
        g.complete();
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(h.fineCalls, isEmpty);

      gates.last.complete();
      await job.coarse;
      await job.fine;
      expect(h.fineCalls, hasLength(1));
    });
  });

  group('B. 成功的結果', () {
    test('1. 第一段：照時間順序列出檔案，放在 coarse/，沒有留下 coarse.part/', () async {
      final h = Harness();
      final job = h.start();
      final coarse = await job.coarse;
      await job.fine;

      expect(coarse.stage, ThumbStage.coarse);
      expect(coarse.files, [
        for (var i = 0; i < 4; i++) '${h.dir}/coarse/c_000$i.jpg',
      ]);
      for (final f in coarse.files) {
        expect(File(f).existsSync(), isTrue, reason: f);
      }
      expect(Directory('${h.dir}/coarse.part').existsSync(), isFalse);
    });

    test('2. 第二段：張數以實際做出來的為準（71 張），放在 fine/', () async {
      final h = Harness(ffmpeg: (args, _) => writeOutputs(args, fineCount: 71));
      final job = h.start();
      await job.coarse;
      final fine = await job.fine;

      expect(fine.stage, ThumbStage.fine);
      expect(fine.files, hasLength(71));
      expect(fine.files.first, '${h.dir}/fine/f_0001.jpg');
      expect(fine.files.last, '${h.dir}/fine/f_0071.jpg');
      expect(Directory('${h.dir}/fine.part').existsSync(), isFalse);
    });

    test('3. 第二段還在做的時候，fine/ 還不存在（不會讀到寫一半的圖）', () async {
      final gate = Completer<void>();
      final h = Harness(
        ffmpeg: (args, _) async {
          if (isFine(args)) {
            final r = await writeOutputs(args);
            await gate.future;
            return r;
          }
          return writeOutputs(args);
        },
      );
      final job = h.start();
      await job.coarse;
      await waitFor(() => h.fineCalls.length == 1);
      expect(Directory('${h.dir}/fine').existsSync(), isFalse);

      gate.complete();
      await job.fine;
      expect(Directory('${h.dir}/fine').existsSync(), isTrue);
    });

    test('4. 第一段最後一張沒做出來（跳到的秒數已經沒有畫面）→ 用前面 3 張', () async {
      final h = Harness(
        ffmpeg: (args, _) async {
          if (args.last.endsWith('c_0003.jpg')) return okResult(args);
          return writeOutputs(args);
        },
      );
      final job = h.start();
      final coarse = await job.coarse;
      await job.fine;
      expect(coarse.files, hasLength(3));
    });

    test('5. 比 4 秒短的影片：第一段只有 1 張', () async {
      final h = Harness(ffmpeg: (args, _) => writeOutputs(args, fineCount: 10));
      final job = h.start(length: const Duration(seconds: 2));
      final coarse = await job.coarse;
      await job.fine;
      expect(coarse.files, ['${h.dir}/coarse/c_0000.jpg']);
    });

    test('6. 資料夾裡有上次留下的舊檔（含 .part）→ 先清掉，結果只有新的', () async {
      final h = Harness(ffmpeg: (args, _) => writeOutputs(args, fineCount: 3));
      for (final sub in ['coarse', 'coarse.part', 'fine', 'fine.part']) {
        Directory('${h.dir}/$sub').createSync(recursive: true);
        File('${h.dir}/$sub/old.jpg').writeAsStringSync('old');
      }
      File('${h.dir}/fine/f_0099.jpg').writeAsStringSync('old');
      final job = h.start();
      await job.coarse;
      final fine = await job.fine;

      expect(h.namesIn('coarse'), [
        'c_0000.jpg',
        'c_0001.jpg',
        'c_0002.jpg',
        'c_0003.jpg',
      ]);
      expect(fine.files, hasLength(3));
      expect(h.namesIn('fine'), ['f_0001.jpg', 'f_0002.jpg', 'f_0003.jpg']);
    });
  });

  group('C. 失敗：完整錯誤，不用空白代替', () {
    test('1. 第一段 4 個裡 1 個失敗 → 錯誤有回傳碼、指令、完整輸出；不留 coarse.part/', () async {
      final h = Harness(
        ffmpeg: (args, _) async {
          if (args.last.endsWith('c_0002.jpg')) {
            return failedResult(args, code: 69, output: 'Invalid data found');
          }
          return writeOutputs(args);
        },
      );
      final job = h.start();
      await expectLater(
        job.coarse,
        throwsA(
          isA<ThumbnailException>().having(
            (e) => e.message,
            '訊息',
            allOf(
              contains('69'),
              contains('Invalid data found'),
              contains('c_0002.jpg'),
              contains('/sdcard/影片 1.mp4'),
            ),
          ),
        ),
      );
      await job.fine;
      expect(Directory('${h.dir}/coarse.part').existsSync(), isFalse);
      expect(Directory('${h.dir}/coarse').existsSync(), isFalse);
    });

    test('2. 第一段失敗，第二段照樣做（做好就能拖）', () async {
      final h = Harness(
        ffmpeg: (args, _) async {
          if (args.last.endsWith('c_0000.jpg')) return failedResult(args);
          return writeOutputs(args);
        },
      );
      final job = h.start();
      await expectLater(job.coarse, throwsA(isA<ThumbnailException>()));
      final fine = await job.fine;
      expect(fine.files, hasLength(72));
    });

    test('3. 第一段中間少一張（第 1 張沒做出來）→ 錯誤，寫出少了哪張', () async {
      final h = Harness(
        ffmpeg: (args, _) async {
          if (args.last.endsWith('c_0001.jpg')) return okResult(args);
          return writeOutputs(args);
        },
      );
      final job = h.start();
      await expectLater(
        job.coarse,
        throwsA(
          isA<ThumbnailException>().having(
            (e) => e.message,
            '訊息',
            contains('c_0001.jpg'),
          ),
        ),
      );
      await job.fine;
    });

    test('4. 第一段一張都沒做出來 → 錯誤', () async {
      final h = Harness(
        ffmpeg: (args, _) async =>
            isFine(args) ? writeOutputs(args) : okResult(args),
      );
      final job = h.start();
      await expectLater(
        job.coarse,
        throwsA(
          isA<ThumbnailException>().having(
            (e) => e.message,
            '訊息',
            contains('0 張'),
          ),
        ),
      );
      await job.fine;
    });

    test('5. 第二段失敗 → 錯誤有完整輸出；第一段的結果還在；不留 fine.part/', () async {
      final h = Harness(
        ffmpeg: (args, _) async {
          if (isFine(args)) {
            return failedResult(
              args,
              code: 1,
              output: 'No space left on device',
            );
          }
          return writeOutputs(args);
        },
      );
      final job = h.start();
      final coarse = await job.coarse;
      await expectLater(
        job.fine,
        throwsA(
          isA<ThumbnailException>().having(
            (e) => e.message,
            '訊息',
            allOf(contains('No space left on device'), contains('fps=5')),
          ),
        ),
      );
      for (final f in coarse.files) {
        expect(File(f).existsSync(), isTrue);
      }
      expect(Directory('${h.dir}/fine.part').existsSync(), isFalse);
      expect(Directory('${h.dir}/fine').existsSync(), isFalse);
    });

    test('6. 第二段回報成功但 0 張 → 錯誤', () async {
      final h = Harness(ffmpeg: (args, _) => writeOutputs(args, fineCount: 0));
      final job = h.start();
      await job.coarse;
      await expectLater(
        job.fine,
        throwsA(
          isA<ThumbnailException>().having(
            (e) => e.message,
            '訊息',
            contains('0 張'),
          ),
        ),
      );
    });

    test('7. 第二段編號有缺（f_0002 不見）→ 錯誤，寫出少了哪張', () async {
      final h = Harness(
        ffmpeg: (args, _) async {
          final r = await writeOutputs(args, fineCount: 5);
          if (isFine(args)) File('${dirOf(args)}/f_0002.jpg').deleteSync();
          return r;
        },
      );
      final job = h.start();
      await job.coarse;
      await expectLater(
        job.fine,
        throwsA(
          isA<ThumbnailException>().having(
            (e) => e.message,
            '訊息',
            contains('f_0002.jpg'),
          ),
        ),
      );
    });

    test('8. FFmpeg 套件本身丟例外 → 錯誤含例外內容', () async {
      final h = Harness(
        ffmpeg: (args, _) async {
          if (isFine(args)) throw StateError('plugin crashed');
          return writeOutputs(args);
        },
      );
      final job = h.start();
      await job.coarse;
      await expectLater(
        job.fine,
        throwsA(
          isA<ThumbnailException>().having(
            (e) => e.message,
            '訊息',
            contains('plugin crashed'),
          ),
        ),
      );
    });

    test('9. 資料夾建不了（上層是檔案）→ 兩段都是錯誤，寫出路徑，沒有跑 FFmpeg', () async {
      final h = Harness();
      File(h.dir).writeAsStringSync('我是檔案，不是資料夾');
      final job = h.start();
      final matcher = throwsA(
        isA<ThumbnailException>().having(
          (e) => e.message,
          '訊息',
          contains(h.dir),
        ),
      );
      await Future.wait([
        expectLater(job.coarse, matcher),
        expectLater(job.fine, matcher),
      ]);
      expect(h.runner.ffmpegCalls, isEmpty);
    });
  });

  group('D. 參數不合理 → 馬上丟錯', () {
    test('1. 影片長度是 0', () {
      final h = Harness();
      expect(() => h.start(length: Duration.zero), throwsArgumentError);
    });

    test('2-2. 相簿位置（content URI）可以，原封不動交給 FFmpeg', () async {
      const uri = 'content://media/picker/1';
      final h = Harness();
      final job = h.start(video: uri);
      await job.coarse;
      await job.fine;
      expect(h.runner.ffmpegCalls, isNotEmpty);
      for (final args in h.runner.ffmpegCalls) {
        expect(args[args.indexOf('-i') + 1], uri);
      }
    });

    test('2. 影片路徑不是 / 開頭', () {
      final h = Harness();
      expect(() => h.start(video: 'a.mp4'), throwsArgumentError);
    });

    test('3. 縮圖資料夾不是 / 開頭', () {
      final h = Harness();
      expect(
        () => h.thumbnailer.start(
          videoPath: '/a.mp4',
          videoLength: const Duration(seconds: 1),
          directory: 'thumbs',
        ),
        throwsArgumentError,
      );
    });
  });

  group('E. 取消（換影片時）', () {
    test('1. 第一段做到一半取消 → 跑中的都被取消、不再開新的、第二段不做；清掉 .part', () async {
      final h = Harness(
        ffmpeg: (args, control) async {
          await control.cancelSignal;
          return cancelledResult(args);
        },
      );
      final job = h.start(length: const Duration(seconds: 145));
      await waitFor(() => h.coarseCalls.length == 4);

      await job.cancel();
      await Future.wait([
        expectLater(job.coarse, throwsA(isA<ThumbnailCancelledException>())),
        expectLater(job.fine, throwsA(isA<ThumbnailCancelledException>())),
      ]);
      expect(h.runner.cancelCalls, 4);
      expect(h.coarseCalls, hasLength(4));
      expect(h.fineCalls, isEmpty);
      expect(Directory('${h.dir}/coarse.part').existsSync(), isFalse);
    });

    test('2. 第二段做到一半取消 → 第二段是「已取消」，第一段結果還在，清掉 fine.part/', () async {
      final h = Harness(
        ffmpeg: (args, control) async {
          if (isFine(args)) {
            await writeOutputs(args, fineCount: 10);
            await control.cancelSignal;
            return cancelledResult(args);
          }
          return writeOutputs(args);
        },
      );
      final job = h.start();
      final coarse = await job.coarse;
      await waitFor(() => h.fineCalls.length == 1);
      await job.cancel();
      await expectLater(job.fine, throwsA(isA<ThumbnailCancelledException>()));
      expect(File(coarse.files.first).existsSync(), isTrue);
      expect(Directory('${h.dir}/fine.part').existsSync(), isFalse);
      expect(Directory('${h.dir}/fine').existsSync(), isFalse);
    });

    test('3. 取消後 FFmpeg 卻回報成功（來不及停）→ 仍然算取消，不換上結果', () async {
      final h = Harness(
        ffmpeg: (args, control) async {
          if (isFine(args)) {
            await control.cancelSignal;
            return writeOutputs(args);
          }
          return writeOutputs(args);
        },
      );
      final job = h.start();
      await job.coarse;
      await waitFor(() => h.fineCalls.length == 1);
      await job.cancel();
      await expectLater(job.fine, throwsA(isA<ThumbnailCancelledException>()));
      expect(Directory('${h.dir}/fine').existsSync(), isFalse);
    });

    test('4. 全部做完後才取消 → 沒事，結果不受影響', () async {
      final h = Harness();
      final job = h.start();
      await job.coarse;
      final fine = await job.fine;
      await job.cancel();
      expect(h.runner.cancelCalls, 0);
      expect(File(fine.files.first).existsSync(), isTrue);
    });

    test('5. 連續取消兩次 → 不出錯', () async {
      final h = Harness(
        ffmpeg: (args, control) async {
          await control.cancelSignal;
          return cancelledResult(args);
        },
      );
      final job = h.start();
      await waitFor(() => h.coarseCalls.length == 4);
      await job.cancel();
      await job.cancel();
      await Future.wait([
        expectLater(job.coarse, throwsA(isA<ThumbnailCancelledException>())),
        expectLater(job.fine, throwsA(isA<ThumbnailCancelledException>())),
      ]);
    });

    test('6. 取消時 FFmpeg 的取消本身丟錯 → 照樣算取消，錯誤寫進訊息', () async {
      final runner = _ThrowingCancelRunner();
      final root = Directory.systemTemp.createTempSync('cutlog_thumb_test_');
      addTearDown(() => root.deleteSync(recursive: true));
      final job = Thumbnailer(runner).start(
        videoPath: '/a.mp4',
        videoLength: const Duration(seconds: 1),
        directory: '${root.path}/t',
      );
      await waitFor(() => runner.started == 1);
      await job.cancel();
      runner.finishAll();
      await Future.wait([
        expectLater(
          job.coarse,
          throwsA(
            isA<ThumbnailCancelledException>().having(
              (e) => e.cancelErrors.join(),
              '取消時的錯誤',
              contains('cancel failed'),
            ),
          ),
        ),
        expectLater(job.fine, throwsA(isA<ThumbnailCancelledException>())),
      ]);
    });
  });
}

/// 從第二段的輸出樣式取出資料夾。
String dirOf(List<String> args) =>
    args.last.substring(0, args.last.lastIndexOf('/'));

/// 第二段的第一次：寫一部分圖，等被停掉；之後照常做完。
FfmpegScript firstFineWaits({bool succeedAnyway = false}) {
  var fines = 0;
  return (args, control) async {
    if (!isFine(args) || fines++ > 0) return writeOutputs(args);
    await writeOutputs(args, fineCount: succeedAnyway ? 72 : 10);
    await control.cancelSignal;
    return succeedAnyway ? okResult(args) : cancelledResult(args);
  };
}

/// 記下 [future] 有沒有結束。
bool Function() watchDone(Future<Object?> future) {
  var done = false;
  future.then((_) => done = true, onError: (_) => done = true);
  return () => done;
}

Future<void> settle() =>
    Future<void>.delayed(const Duration(milliseconds: 100));

void pauseTests() {
  group('F. 匯出時暫停第二段', () {
    test('1. 第二段做到一半暫停：停掉 FFmpeg、清掉半成品、結果先不給', () async {
      final h = Harness(ffmpeg: firstFineWaits());
      final job = h.start();
      await job.coarse;
      final done = watchDone(job.fine);
      await waitFor(() => h.fineCalls.length == 1);

      await job.pause();
      await waitFor(() => !Directory('${h.dir}/fine.part').existsSync());
      await settle();

      expect(h.runner.cancelCalls, 1);
      expect(done(), isFalse);
      expect(h.fineCalls, hasLength(1));
      expect(Directory('${h.dir}/fine').existsSync(), isFalse);

      job.resume();
      final set = await job.fine;
      expect(h.fineCalls, hasLength(2));
      expect(set.files, hasLength(72));
      expect(h.namesIn('coarse'), hasLength(4));
    });

    test('2. 第一段還在做就暫停：第一段照做完，第二段等繼續才開始', () async {
      final h = Harness();
      final job = h.start();
      await job.pause();
      await job.coarse;
      await settle();
      expect(h.fineCalls, isEmpty);
      expect(h.runner.cancelCalls, 0);

      job.resume();
      await job.fine;
      expect(h.fineCalls, hasLength(1));
    });

    test('3. 暫停中取消：第二段以「已取消」結束，不留半成品', () async {
      final h = Harness(ffmpeg: firstFineWaits());
      final job = h.start();
      await job.coarse;
      final cancelled = expectLater(
        job.fine,
        throwsA(isA<ThumbnailCancelledException>()),
      );
      await waitFor(() => h.fineCalls.length == 1);
      await job.pause();
      await job.cancel();
      await cancelled;
      expect(Directory('${h.dir}/fine.part').existsSync(), isFalse);
      expect(h.fineCalls, hasLength(1));
    });

    test('4. 取消後再暫停、繼續：什麼都不發生', () async {
      final h = Harness();
      final job = h.start();
      final coarse = job.coarse.then<void>((_) {}, onError: (_) {});
      final fine = job.fine.then<void>((_) {}, onError: (_) {});
      await job.cancel();
      await job.pause();
      job.resume();
      await coarse;
      await fine;
    });

    test('5. 沒暫停就繼續、連按兩次暫停、做完後暫停：都不出錯', () async {
      final h = Harness(ffmpeg: firstFineWaits());
      final job = h.start();
      job.resume();
      await job.coarse;
      await waitFor(() => h.fineCalls.length == 1);
      await job.pause();
      await job.pause();
      expect(h.runner.cancelCalls, 1);
      job.resume();
      job.resume();
      await job.fine;
      await job.pause();
      job.resume();
      expect(h.fineCalls, hasLength(2));
    });

    test('6. 停得太晚（FFmpeg 已經回報成功）：照樣丟掉重做，不拿可能不完整的', () async {
      final h = Harness(ffmpeg: firstFineWaits(succeedAnyway: true));
      final job = h.start();
      await job.coarse;
      await waitFor(() => h.fineCalls.length == 1);
      await job.pause();
      job.resume();
      final set = await job.fine;
      expect(h.fineCalls, hasLength(2));
      expect(set.files, hasLength(72));
    });

    test('7. 暫停後馬上繼續（上一個還沒回報停了）：不算失敗，重做', () async {
      final h = Harness(ffmpeg: firstFineWaits());
      final job = h.start();
      await job.coarse;
      await waitFor(() => h.fineCalls.length == 1);
      final pausing = job.pause();
      job.resume();
      await pausing;
      final set = await job.fine;
      expect(h.fineCalls, hasLength(2));
      expect(set.files, hasLength(72));
    });

    test('8. 停不掉 FFmpeg：pause 丟完整錯誤；那一次照常做完就直接用', () async {
      final gate = Completer<void>();
      final runner = _GatedFineRunner(gate);
      final h = Harness();
      final job = Thumbnailer(runner).start(
        videoPath: '/sdcard/a.mp4',
        videoLength: const Duration(seconds: 3),
        directory: h.dir,
      );
      await job.coarse;
      await waitFor(() => runner.fineStarted == 1);
      await expectLater(
        job.pause(),
        throwsA(
          isA<ThumbnailException>().having(
            (e) => e.message,
            'message',
            allOf(contains('停不下'), contains('cancel failed')),
          ),
        ),
      );
      gate.complete();
      final set = await job.fine;
      expect(set.files, hasLength(72));
      expect(runner.fineStarted, 1);
    });

    test('9. 暫停、繼續好幾輪：最後仍然做完', () async {
      var fines = 0;
      final h = Harness(
        ffmpeg: (args, control) async {
          if (!isFine(args) || ++fines > 3) return writeOutputs(args);
          await control.cancelSignal;
          return cancelledResult(args);
        },
      );
      final job = h.start();
      await job.coarse;
      for (var i = 1; i <= 3; i++) {
        await waitFor(() => h.fineCalls.length == i);
        await job.pause();
        job.resume();
      }
      expect((await job.fine).files, hasLength(72));
      expect(h.fineCalls, hasLength(4));
    });

    test('10. 沒暫停、FFmpeg 失敗：照舊是完整錯誤', () async {
      final h = Harness(
        ffmpeg: (args, control) async => isFine(args)
            ? failedResult(args, output: 'fine boom')
            : writeOutputs(args),
      );
      final job = h.start();
      await job.coarse;
      await expectLater(
        job.fine,
        throwsA(
          isA<ThumbnailException>().having(
            (e) => e.message,
            'message',
            contains('fine boom'),
          ),
        ),
      );
    });
  });
}

/// 第二段要等 [gate]、取消會丟錯的假執行器。
class _GatedFineRunner implements MediaRunner {
  _GatedFineRunner(this.gate);

  final Completer<void> gate;
  int fineStarted = 0;

  @override
  FfmpegJob startFfmpeg(List<String> arguments) {
    Future<MediaResult> run() async {
      if (isFine(arguments)) {
        fineStarted++;
        await gate.future;
      }
      return writeOutputs(arguments);
    }

    return FfmpegJob(
      result: run(),
      cancel: () async => throw StateError('cancel failed'),
    );
  }

  @override
  Future<MediaResult> runFfprobe(List<String> arguments) =>
      throw StateError('不該呼叫 ffprobe');
}

/// 取消時會丟錯的假執行器。
class _ThrowingCancelRunner implements MediaRunner {
  final List<Completer<MediaResult>> _pending = [];
  final List<List<String>> _args = [];

  @override
  FfmpegJob startFfmpeg(List<String> arguments) {
    final c = Completer<MediaResult>();
    _pending.add(c);
    _args.add(arguments);
    return FfmpegJob(
      result: c.future,
      cancel: () async => throw StateError('cancel failed'),
    );
  }

  int get started => _pending.length;

  void finishAll() {
    for (var i = 0; i < _pending.length; i++) {
      if (!_pending[i].isCompleted) {
        _pending[i].complete(cancelledResult(_args[i]));
      }
    }
  }

  @override
  Future<MediaResult> runFfprobe(List<String> arguments) =>
      throw StateError('不該呼叫 ffprobe');
}
