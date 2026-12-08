import 'dart:async';

import 'package:app/logic/thumb_index.dart';
import 'package:app/media/thumb_store.dart';
import 'package:app/media/thumbnailer.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_thumbs.dart';
import 'fake_video_picker.dart';
import 'fake_trim.dart';

const pathA = '/data/a.mp4';
const pathB = '/data/b.mp4';
const length = Duration(milliseconds: 14400);

class Env {
  Env() {
    final runner = FakeMediaRunner(
      onFfmpeg: (args, control) async => throw StateError('不該執行 FFmpeg'),
      onProbe: (args) => probeFails
          ? failedResult(args, output: 'probe boom')
          : okResult(args, probeJson()),
    );
    container = ProviderContainer.test(
      overrides: [
        ...trimOverrides(),
        videoPickerProvider.overrideWithValue(
          FakeVideoPicker(() async => next),
        ),
        mediaRunnerProvider.overrideWithValue(runner),
        thumbStoreProvider.overrideWithValue(store),
        thumbStarterProvider.overrideWithValue(starter.call),
      ],
    );
    container.listen(thumbsControllerProvider, (_, _) {});
  }

  final store = FakeThumbStore();
  final starter = FakeThumbStarter();
  late final ProviderContainer container;
  String? next;
  bool probeFails = false;

  ThumbsState get state => container.read(thumbsControllerProvider);
  ThumbsActive get active => state as ThumbsActive;

  Future<void> pick(String? path) async {
    next = path;
    await container.read(importControllerProvider.notifier).pick();
    await pumpEventQueue();
  }

  Future<void> coarseDone([int job = 0, int count = 4]) async {
    starter.jobs[job].coarse.complete(thumbSet(ThumbStage.coarse, count));
    await pumpEventQueue();
  }

  Future<void> fineDone([int job = 0, int count = 72]) async {
    starter.jobs[job].fine.complete(thumbSet(ThumbStage.fine, count));
    await pumpEventQueue();
  }
}

void main() {
  test('1. 還沒選影片：沒有縮圖工作', () async {
    final env = Env();
    await pumpEventQueue();
    expect(env.state, isA<ThumbsNone>());
    expect(env.store.log, isEmpty);
  });

  test('2. 選影片：用影像長度和 store 給的資料夾開始，狀態是準備中', () async {
    final env = Env();
    await env.pick(pathA);
    final job = env.starter.single;
    expect(job.videoPath, pathA);
    expect(job.videoLength, length);
    expect(job.directory, '/t$pathA');
    expect(env.active.path, pathA);
    expect(env.active.set, isNull);
    expect(env.active.errors, isEmpty);
  });

  test('3. 第一段好了用第一段，第二段好了換第二段，然後寫完成標記', () async {
    final env = Env();
    await env.pick(pathA);
    await env.coarseDone();
    expect(env.active.set!.stage, ThumbStage.coarse);
    expect(env.store.log, isNot(contains('mark /t$pathA')));
    await env.fineDone();
    expect(env.active.set!.stage, ThumbStage.fine);
    expect(env.store.log, contains('mark /t$pathA'));
  });

  test('4. store 有現成的：直接用第二段，不跑 FFmpeg', () async {
    final env = Env();
    env.store.cached = (
      thumbSet(ThumbStage.coarse, 4),
      thumbSet(ThumbStage.fine, 72),
    );
    await env.pick(pathA);
    expect(env.starter.jobs, isEmpty);
    expect(env.active.set!.stage, ThumbStage.fine);
  });

  test('5. 依位置拿縮圖；超過影像長度或小於 0 夾在範圍內', () async {
    final env = Env();
    await env.pick(pathA);
    expect(env.active.fileAt(Duration.zero), isNull);
    await env.coarseDone();
    final s = env.active;
    expect(s.fileAt(Duration.zero), '/t/coarse/0.jpg');
    expect(s.fileAt(const Duration(seconds: 4)), '/t/coarse/1.jpg');
    // 播放器的總長度可能比影像長（聲音比較長）
    expect(s.fileAt(const Duration(seconds: 99)), '/t/coarse/3.jpg');
    expect(s.fileAt(const Duration(seconds: -1)), '/t/coarse/0.jpg');
  });

  test('6. 第一段失敗：完整錯誤；第二段之後成功就用第二段、錯誤留著', () async {
    final env = Env();
    await env.pick(pathA);
    env.starter.single.coarse.completeError(const ThumbnailException('第一段炸了'));
    await pumpEventQueue();
    expect(env.active.set, isNull);
    expect(env.active.errors.single, contains('第一段炸了'));
    await env.fineDone();
    expect(env.active.set!.stage, ThumbStage.fine);
    expect(env.active.errors.single, contains('第一段炸了'));
    expect(env.store.log, isNot(contains('mark /t$pathA')));
  });

  test('7. 第二段失敗：繼續用第一段，顯示錯誤，不寫標記', () async {
    final env = Env();
    await env.pick(pathA);
    await env.coarseDone();
    env.starter.single.fine.completeError(const ThumbnailException('第二段炸了'));
    await pumpEventQueue();
    expect(env.active.set!.stage, ThumbStage.coarse);
    expect(env.active.errors.single, contains('第二段炸了'));
    expect(env.store.log, isNot(contains('mark /t$pathA')));
  });

  test('8. 兩段是同一個錯誤（資料夾準備失敗）：只顯示一次', () async {
    final env = Env();
    await env.pick(pathA);
    const error = ThumbnailException('空間不足');
    env.starter.single.coarse.completeError(error);
    env.starter.single.fine.completeError(error);
    await pumpEventQueue();
    expect(env.active.errors, hasLength(1));
  });

  test('9. 非預期例外：訊息含 stack trace', () async {
    final env = Env();
    await env.pick(pathA);
    env.starter.single.coarse.completeError(
      StateError('怪事'),
      StackTrace.fromString('#0 somewhere'),
    );
    await pumpEventQueue();
    expect(env.active.errors.single, contains('怪事'));
    expect(env.active.errors.single, contains('#0 somewhere'));
  });

  test('10. store.open 失敗：完整錯誤，不開始做', () async {
    final env = Env();
    env.store.openError = const ThumbStoreException('開不了資料夾');
    await env.pick(pathA);
    expect(env.starter.jobs, isEmpty);
    expect(env.active.errors.single, contains('開不了資料夾'));
  });

  test('11. 開始工作就丟例外：完整錯誤', () async {
    final env = Env();
    env.starter.error = ArgumentError('路徑不對');
    await env.pick(pathA);
    expect(env.active.errors.single, contains('路徑不對'));
  });

  test('12. store 的警告、寫標記失敗、清不掉舊的：都看得到', () async {
    final env = Env();
    env.store.warnings = ['清不掉上次的'];
    env.store.markError = const ThumbStoreException('寫不了紀錄');
    await env.pick(pathA);
    await env.coarseDone();
    await env.fineDone();
    expect(env.active.warnings, contains('清不掉上次的'));
    expect(env.active.warnings.join(), contains('寫不了紀錄'));
    expect(env.active.errors, isEmpty);
    expect(env.active.set!.stage, ThumbStage.fine);

    env.store
      ..warnings = const []
      ..markError = null
      ..discardProblem = '刪不掉舊縮圖 /x';
    await env.pick(pathB);
    expect(env.active.path, pathB);
    expect(env.active.warnings, contains('刪不掉舊縮圖 /x'));
  });

  test('13. 做到一半換影片：舊的取消、刪掉，再開新的', () async {
    final env = Env();
    await env.pick(pathA);
    await env.pick(pathB);
    expect(env.starter.jobs[0].cancelCalls, 1);
    expect(env.store.log, ['open $pathA', 'discard /t$pathA', 'open $pathB']);
    expect(env.active.path, pathB);
    expect(env.active.errors, isEmpty);
  });

  test('14. 舊工作停得慢：等它停好才刪、才開新的；舊結果不會跑到新影片', () async {
    final env = Env();
    await env.pick(pathA);
    env.starter.jobs[0].finishOnCancel = false;
    await env.pick(pathB);
    expect(env.store.log, ['open $pathA']);
    expect(
      env.state,
      isNot(isA<ThumbsActive>().having((s) => s.set, 'set', isNotNull)),
    );
    await env.coarseDone(0); // 舊的第一段這時才做完
    expect(
      env.state,
      isNot(isA<ThumbsActive>().having((s) => s.set, 'set', isNotNull)),
    );
    env.starter.jobs[0].finishCancelled();
    await pumpEventQueue();
    expect(env.store.log, ['open $pathA', 'discard /t$pathA', 'open $pathB']);
    expect(env.active.path, pathB);
    expect(env.active.set, isNull);
  });

  test('15. store.open 還沒回來就換影片：舊的不開工、拿到的位置丟掉', () async {
    final env = Env();
    final gate = Completer<void>();
    env.store.openGate = gate;
    await env.pick(pathA);
    await env.pick(pathB);
    gate.complete();
    await pumpEventQueue();
    expect(env.starter.jobs.map((j) => j.videoPath), [pathB]);
    expect(env.store.log, contains('discard /t$pathA'));
    expect(env.active.path, pathB);
  });

  test('16. 取消時丟錯：只記錄，新影片照常', () async {
    final env = Env();
    await env.pick(pathA);
    env.starter.jobs[0].cancelError = StateError('停不下來');
    await env.pick(pathB);
    expect(env.starter.jobs, hasLength(2));
    expect(env.active.path, pathB);
  });

  test('17. 連續換 10 支：舊的每一個都取消過，只剩最後一支', () async {
    final env = Env();
    for (var i = 0; i < 10; i++) {
      await env.pick('/data/$i.mp4');
    }
    expect(env.starter.jobs, hasLength(10));
    expect(env.starter.jobs.take(9).map((j) => j.cancelCalls), everyElement(1));
    expect(env.starter.jobs.last.cancelCalls, 0);
    expect(env.active.path, '/data/9.mp4');
  });

  test('18. 選的時候按取消：縮圖不重做', () async {
    final env = Env();
    await env.pick(pathA);
    await env.coarseDone();
    await env.pick(null);
    expect(env.starter.jobs, hasLength(1));
    expect(env.starter.single.cancelCalls, 0);
    expect(env.active.set, isNotNull);
  });

  test('19. 匯入失敗：停掉舊工作，狀態清空', () async {
    final env = Env();
    await env.pick(pathA);
    env.probeFails = true;
    await env.pick(pathB);
    expect(env.starter.single.cancelCalls, 1);
    expect(env.state, isA<ThumbsNone>());
    expect(env.store.log, contains('discard /t$pathA'));
  });

  test('20. 被丟掉時（畫面關掉）：取消工作、之後的結果不出錯', () async {
    final env = Env();
    await env.pick(pathA);
    final job = env.starter.single;
    job.finishOnCancel = false;
    env.container.dispose();
    expect(job.cancelCalls, 1);
    job.coarse.complete(thumbSet(ThumbStage.coarse, 4));
    job.fine.complete(thumbSet(ThumbStage.fine, 72));
    await pumpEventQueue();
    expect(env.store.log, isNot(contains('mark /t$pathA')));
  });

  test('21. 先選好影片，controller 後來才被建立：照樣開始做', () async {
    final store = FakeThumbStore();
    final starter = FakeThumbStarter();
    final container = ProviderContainer.test(
      overrides: [
        ...trimOverrides(),
        videoPickerProvider.overrideWithValue(
          FakeVideoPicker(() async => pathA),
        ),
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (args, control) async => throw StateError('不該'),
            onProbe: (args) => okResult(args, probeJson()),
          ),
        ),
        thumbStoreProvider.overrideWithValue(store),
        thumbStarterProvider.overrideWithValue(starter.call),
      ],
    );
    container.listen(importControllerProvider, (_, _) {});
    await container.read(importControllerProvider.notifier).pick();
    container.listen(thumbsControllerProvider, (_, _) {});
    await pumpEventQueue();
    expect(starter.jobs, hasLength(1));
  });

  group('匯出時暫停', () {
    ThumbsController controller(Env env) =>
        env.container.read(thumbsControllerProvider.notifier);

    test('暫停、繼續交給目前的工作', () async {
      final env = Env();
      await env.pick(pathA);

      await controller(env).pause();
      expect(env.starter.single.pauseCalls, 1);
      expect(env.starter.single.resumeCalls, 0);

      controller(env).resume();
      expect(env.starter.single.resumeCalls, 1);
    });

    test('工作還沒開始就暫停 → 一開始就是暫停的', () async {
      final env = Env();
      final gate = env.store.openGate = Completer<void>();
      await env.pick(pathA);
      expect(env.starter.jobs, isEmpty);

      await controller(env).pause();
      gate.complete();
      await pumpEventQueue();

      expect(env.starter.single.pauseCalls, 1);
    });

    test('工作開始前就繼續了 → 不暫停', () async {
      final env = Env();
      final gate = env.store.openGate = Completer<void>();
      await env.pick(pathA);

      await controller(env).pause();
      controller(env).resume();
      gate.complete();
      await pumpEventQueue();

      expect(env.starter.single.pauseCalls, 0);
    });

    test('沒有影片時暫停、繼續：不出錯', () async {
      final env = Env();
      await controller(env).pause();
      controller(env).resume();
      expect(env.state, isA<ThumbsNone>());
    });

    test('停不掉 → 完整錯誤放在警告', () async {
      final env = Env();
      await env.pick(pathA);
      env.starter.single.pauseError = const ThumbnailException('停不下 boom');

      await controller(env).pause();

      expect(env.active.warnings.single, contains('停不下 boom'));
    });

    test('暫停中第一段做好照樣顯示', () async {
      final env = Env();
      await env.pick(pathA);
      await controller(env).pause();
      await env.coarseDone();
      expect(env.active.set?.stage, ThumbStage.coarse);
    });
  });

  test('沒指定打包參數：縮圖用方法 2（放正式資料夾）', () {
    final container = ProviderContainer.test();
    expect(container.read(thumbStoreProvider), isA<CachedThumbStore>());
  });
}
