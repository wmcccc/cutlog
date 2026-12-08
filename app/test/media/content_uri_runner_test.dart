import 'dart:async';

import 'package:app/media/content_uri_runner.dart';
import 'package:app/media/media_runner.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_media_runner.dart';

void main() {
  const uri = 'content://media/picker/1';
  late FakeMediaRunner inner;
  late List<String> resolved;
  late Future<String> Function(String) resolve;
  late ContentUriMediaRunner runner;

  setUp(() {
    inner = FakeMediaRunner(
      onFfmpeg: (args, _) async => okResult(args, 'done'),
      onProbe: (args) => okResult(args, '{}'),
    );
    resolved = [];
    resolve = (u) async {
      resolved.add(u);
      return 'saf:${resolved.length}.mp4';
    };
    runner = ContentUriMediaRunner(inner, resolve: (u) => resolve(u));
  });

  group('一般路徑', () {
    test('參數原封不動，不轉換', () async {
      final args = ['-i', '/a/中 文.mp4', '/out.mp4'];
      await runner.startFfmpeg(args).result;
      await runner.runFfprobe(['/a.mp4']);
      expect(inner.ffmpegCalls.single, args);
      expect(inner.probeCalls.single, ['/a.mp4']);
      expect(resolved, isEmpty);
    });

    test('馬上就開始（不多等一輪）', () {
      runner.startFfmpeg(['-i', '/a.mp4']);
      expect(inner.ffmpegCalls, hasLength(1));
    });
  });

  group('相簿位置', () {
    test('FFmpeg 收到代號；結果裡的參數還是原本的位置', () async {
      final result = await runner.startFfmpeg(['-i', uri, '/out.mp4']).result;
      expect(inner.ffmpegCalls.single, ['-i', 'saf:1.mp4', '/out.mp4']);
      expect(result.arguments, ['-i', uri, '/out.mp4']);
      expect(result.success, isTrue);
      expect(result.returnCode, 0);
      expect(result.output, 'done');
    });

    test('ffprobe 一樣', () async {
      final result = await runner.runFfprobe(['-v', 'error', uri]);
      expect(inner.probeCalls.single, ['-v', 'error', 'saf:1.mp4']);
      expect(result.arguments, ['-v', 'error', uri]);
      expect(result.output, '{}');
    });

    test('每次執行都換新代號', () async {
      await runner.startFfmpeg(['-i', uri]).result;
      await runner.startFfmpeg(['-i', uri]).result;
      await runner.runFfprobe([uri]);
      expect(resolved, [uri, uri, uri]);
      expect(inner.ffmpegCalls.map((a) => a.last), ['saf:1.mp4', 'saf:2.mp4']);
    });

    test('失敗的結果照樣傳回來', () async {
      inner = FakeMediaRunner(
        onFfmpeg: (args, _) async => failedResult(args, code: 7, output: 'bad'),
        onProbe: okResult,
      );
      runner = ContentUriMediaRunner(inner, resolve: (u) => resolve(u));
      final result = await runner.startFfmpeg(['-i', uri]).result;
      expect(result.success, isFalse);
      expect(result.returnCode, 7);
      expect(result.output, 'bad');
    });

    test('換不到代號（權限沒了、原片刪掉）：失敗結果含位置和完整原因，不執行', () async {
      resolve = (_) async => throw StateError('SecurityException: 沒權限');
      final ffmpeg = await runner.startFfmpeg(['-i', uri]).result;
      final probe = await runner.runFfprobe([uri]);
      for (final result in [ffmpeg, probe]) {
        expect(result.success, isFalse);
        expect(result.cancelled, isFalse);
        expect(result.returnCode, isNull);
        expect(result.output, contains(uri));
        expect(result.output, contains('SecurityException: 沒權限'));
      }
      expect(inner.ffmpegCalls, isEmpty);
      expect(inner.probeCalls, isEmpty);
    });
  });

  group('取消', () {
    test('換代號途中取消：不啟動 FFmpeg，結果是取消', () async {
      final gate = Completer<String>();
      resolve = (_) => gate.future;
      final job = runner.startFfmpeg(['-i', uri]);
      await job.cancel();
      gate.complete('saf:1.mp4');
      final result = await job.result;
      expect(result.cancelled, isTrue);
      expect(result.success, isFalse);
      expect(inner.ffmpegCalls, isEmpty);
    });

    test('換代號卡住（例如雲端影片）時取消：結果照樣回得來', () async {
      resolve = (_) => Completer<String>().future;
      final job = runner.startFfmpeg(['-i', uri]);
      await job.cancel();
      expect((await job.result).cancelled, isTrue);
    });

    test('取消之後換代號才失敗：算取消，不算失敗', () async {
      final gate = Completer<String>();
      resolve = (_) => gate.future;
      final job = runner.startFfmpeg(['-i', uri]);
      await job.cancel();
      gate.completeError(StateError('x'));
      expect((await job.result).cancelled, isTrue);
    });

    test('FFmpeg 已經在跑：取消傳給它', () async {
      inner = FakeMediaRunner(
        onFfmpeg: (args, control) async {
          await control.cancelSignal;
          return cancelledResult(args);
        },
        onProbe: okResult,
      );
      runner = ContentUriMediaRunner(inner, resolve: (u) => resolve(u));
      final job = runner.startFfmpeg(['-i', uri]);
      await pumpEventQueue();
      expect(inner.ffmpegCalls, hasLength(1));
      await job.cancel();
      expect((await job.result).cancelled, isTrue);
      expect(inner.cancelCalls, 1);
    });

    test('結束後、重複呼叫取消都不出錯', () async {
      final job = runner.startFfmpeg(['-i', uri]);
      expect((await job.result).success, isTrue);
      await job.cancel();
      await job.cancel();
    });
  });

  test('FFmpeg 啟動時丟例外：從 result 丟出來', () async {
    inner = FakeMediaRunner(
      onFfmpeg: (_, _) => Future<MediaResult>.error(StateError('啟動失敗')),
      onProbe: okResult,
    );
    runner = ContentUriMediaRunner(inner, resolve: (u) => resolve(u));
    await expectLater(
      runner.startFfmpeg(['-i', uri]).result,
      throwsA(isA<StateError>()),
    );
  });
}
