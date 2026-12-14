import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/logic/thumb_index.dart';
import 'package:app/media/thumb_store.dart';
import 'package:app/media/thumbnailer.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_thumbs.dart';
import 'fake_trim.dart';
import 'fake_video_picker.dart';

const pathA = '/data/a.mp4';
const pathB = '/data/b.mp4';
const pathC = '/data/c.mp4';
const pathD = '/data/d.mp4';
const length = Duration(milliseconds: 14400);

Clip clip(String path) => Clip(file: path, start: 0, end: 100);

class Env {
  Env() {
    container = ProviderContainer.test(
      overrides: [
        ...trimOverrides(store: timeline, readyTimeline: false),
        videoPickerProvider.overrideWithValue(
          FakeVideoPicker(() async => next),
        ),
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (args, control) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => args.any(unreadable.contains)
                ? failedResult(args, output: 'probe boom')
                : okResult(args, probeJson()),
          ),
        ),
        thumbStoreProvider.overrideWithValue(store),
        thumbStarterProvider.overrideWithValue(starter.call),
      ],
    );
  }

  final timeline = FakeTimelineStore();
  final store = FakeThumbStore();
  final starter = FakeThumbStarter();
  final unreadable = <String>{};
  late final ProviderContainer container;
  String? next;

  /// 時間軸上放這些影片，打開剪輯頁。
  Future<void> start([List<String> paths = const []]) async {
    timeline.stored = [for (final p in paths) clip(p)];
    await container.read(timelineControllerProvider.notifier).load();
    watch();
    await pumpEventQueue();
  }

  ProviderSubscription<ThumbsState> watch() =>
      container.listen(thumbsControllerProvider, (_, _) {});

  ThumbsState get state => container.read(thumbsControllerProvider);
  ThumbsController get controller =>
      container.read(thumbsControllerProvider.notifier);
  ImportController get import =>
      container.read(importControllerProvider.notifier);
  List<String> get started => [for (final j in starter.jobs) j.videoPath];

  Future<void> pick(String? path) async {
    next = path;
    await import.pick();
    await pumpEventQueue();
  }

  Future<void> open(int index) async {
    await import.open(index);
    await pumpEventQueue();
  }

  Future<void> coarseDone([int job = 0]) async {
    starter.jobs[job].coarse.complete(thumbSet(ThumbStage.coarse, 4));
    await pumpEventQueue();
  }

  Future<void> fineDone([int job = 0]) async {
    starter.jobs[job].fine.complete(thumbSet(ThumbStage.fine, 72));
    await pumpEventQueue();
  }

  Future<void> done(int job) async {
    await coarseDone(job);
    await fineDone(job);
  }
}

void main() {
  group('單支影片', () {
    test('時間軸沒有片段：沒有縮圖工作', () async {
      final env = Env();
      await env.start();
      expect(env.state.videos, isEmpty);
      expect(env.store.log, isEmpty);
    });

    test('照片、黑白、定格不做拖動縮圖（只做影片）', () async {
      final env = Env();
      env.timeline.stored = [
        Clip.photo(pathB, frames: 180),
        Clip.black(frames: 60),
        Clip.freeze(pathC, at: 10, frames: 180),
        clip(pathA),
      ];
      await env.container.read(timelineControllerProvider.notifier).load();
      env.watch();
      await pumpEventQueue();
      expect(env.started, [pathA]);
      await env.done(0);
      expect(env.state.videos.keys, [pathA]);
      expect(env.starter.jobs, hasLength(1));
    });

    test('用影像長度和 store 給的資料夾開始，狀態是準備中', () async {
      final env = Env();
      await env.start([pathA]);
      final job = env.starter.single;
      expect(job.videoPath, pathA);
      expect(job.videoLength, length);
      expect(job.directory, '/t$pathA');
      expect(env.state[pathA]!.set, isNull);
      expect(env.state[pathA]!.errors, isEmpty);
    });

    test('第一段好了用第一段，第二段好了換第二段，然後寫完成標記', () async {
      final env = Env();
      await env.start([pathA]);
      await env.coarseDone();
      expect(env.state[pathA]!.set!.stage, ThumbStage.coarse);
      expect(env.store.log, isNot(contains('mark /t$pathA')));
      await env.fineDone();
      expect(env.state[pathA]!.set!.stage, ThumbStage.fine);
      expect(env.store.log, contains('mark /t$pathA'));
    });

    test('store 有現成的：直接用第二段，不跑 FFmpeg', () async {
      final env = Env();
      env.store.cached = (
        thumbSet(ThumbStage.coarse, 4),
        thumbSet(ThumbStage.fine, 72),
      );
      await env.start([pathA, pathB]);
      expect(env.starter.jobs, isEmpty);
      expect(env.state[pathA]!.set!.stage, ThumbStage.fine);
      expect(env.state[pathB]!.set!.stage, ThumbStage.fine);
    });

    test('依位置拿縮圖；超過影像長度或小於 0 夾在範圍內', () async {
      final env = Env();
      await env.start([pathA]);
      expect(env.state[pathA]!.fileAt(Duration.zero), isNull);
      await env.coarseDone();
      final s = env.state[pathA]!;
      expect(s.fileAt(Duration.zero), '/t/coarse/0.jpg');
      expect(s.fileAt(const Duration(seconds: 4)), '/t/coarse/1.jpg');
      // 播放器的總長度可能比影像長（聲音比較長）
      expect(s.fileAt(const Duration(seconds: 99)), '/t/coarse/3.jpg');
      expect(s.fileAt(const Duration(seconds: -1)), '/t/coarse/0.jpg');
    });
  });

  group('錯誤', () {
    test('第一段失敗：完整錯誤；第二段之後成功就用第二段、錯誤留著', () async {
      final env = Env();
      await env.start([pathA]);
      env.starter.single.coarse.completeError(
        const ThumbnailException('第一段炸了'),
      );
      await pumpEventQueue();
      expect(env.state[pathA]!.set, isNull);
      expect(env.state[pathA]!.errors.single, contains('第一段炸了'));
      await env.fineDone();
      expect(env.state[pathA]!.set!.stage, ThumbStage.fine);
      expect(env.state[pathA]!.errors.single, contains('第一段炸了'));
      expect(env.store.log, isNot(contains('mark /t$pathA')));
    });

    test('第二段失敗：繼續用第一段，不寫標記，換做下一支', () async {
      final env = Env();
      await env.start([pathA, pathB]);
      await env.coarseDone();
      env.starter.jobs[0].fine.completeError(const ThumbnailException('第二段炸了'));
      await pumpEventQueue();
      expect(env.state[pathA]!.set!.stage, ThumbStage.coarse);
      expect(env.state[pathA]!.errors.single, contains('第二段炸了'));
      expect(env.store.log, isNot(contains('mark /t$pathA')));
      expect(env.started, [pathA, pathB]);
    });

    test('兩段是同一個錯誤：只顯示一次', () async {
      final env = Env();
      await env.start([pathA]);
      const error = ThumbnailException('空間不足');
      env.starter.single.coarse.completeError(error);
      env.starter.single.fine.completeError(error);
      await pumpEventQueue();
      expect(env.state[pathA]!.errors, hasLength(1));
    });

    test('非預期例外：訊息含 stack trace', () async {
      final env = Env();
      await env.start([pathA]);
      env.starter.single.coarse.completeError(
        StateError('怪事'),
        StackTrace.fromString('#0 somewhere'),
      );
      await pumpEventQueue();
      expect(env.state[pathA]!.errors.single, contains('怪事'));
      expect(env.state[pathA]!.errors.single, contains('#0 somewhere'));
    });

    test('讀不到影片資訊：那支記錯誤，其他照做', () async {
      final env = Env();
      env.unreadable.add(pathA);
      await env.start([pathA, pathB]);
      expect(env.state[pathA]!.errors.single, contains('probe boom'));
      expect(env.started, [pathB]);
    });

    test('store.open 失敗：完整錯誤，不開始做，也不會一直重試', () async {
      final env = Env();
      env.store.openError = const ThumbStoreException('開不了資料夾');
      await env.start([pathA]);
      expect(env.starter.jobs, isEmpty);
      expect(env.state[pathA]!.errors.single, contains('開不了資料夾'));
      expect(env.store.log, ['open $pathA']);
    });

    test('開始工作就丟例外：完整錯誤', () async {
      final env = Env();
      env.starter.error = ArgumentError('路徑不對');
      await env.start([pathA]);
      expect(env.state[pathA]!.errors.single, contains('路徑不對'));
    });

    test('工作自己回報取消（沒人叫停）：記錯誤，不會一直重做', () async {
      final env = Env();
      await env.start([pathA]);
      env.starter.single.finishCancelled();
      await pumpEventQueue();
      expect(env.starter.jobs, hasLength(1));
      expect(env.state[pathA]!.errors.single, contains('沒有做完'));
    });

    test('store 的警告、寫標記失敗、整理不掉舊的：都看得到', () async {
      final env = Env();
      env.store
        ..warnings = ['清不掉上次的']
        ..markError = const ThumbStoreException('寫不了紀錄')
        ..pruneProblems = ['刪不掉舊縮圖 /x'];
      await env.start([pathA]);
      await env.done(0);
      expect(env.state[pathA]!.warnings, contains('清不掉上次的'));
      expect(env.state[pathA]!.warnings.join(), contains('寫不了紀錄'));
      expect(env.state[pathA]!.errors, isEmpty);
      expect(env.state[pathA]!.set!.stage, ThumbStage.fine);
      expect(env.state.warnings, ['刪不掉舊縮圖 /x']);
    });

    test('失敗的那支再打開時重試', () async {
      final env = Env();
      await env.start([pathA]);
      env.starter.single.coarse.completeError(const ThumbnailException('x'));
      env.starter.single.fine.completeError(const ThumbnailException('x'));
      await pumpEventQueue();
      await env.open(0);
      expect(env.starter.jobs, hasLength(2));
      expect(env.state[pathA]!.errors, isEmpty);
    });
  });

  group('多支影片', () {
    test('一次只做一支，做完換下一支；做好的都留著', () async {
      final env = Env();
      await env.start([pathA, pathB, pathC]);
      expect(env.started, [pathA]);
      await env.done(0);
      expect(env.started, [pathA, pathB]);
      await env.done(1);
      await env.done(2);
      expect(env.started, [pathA, pathB, pathC]);
      for (final p in [pathA, pathB, pathC]) {
        expect(env.state[p]!.set!.stage, ThumbStage.fine);
      }
    });

    test('離播放線近的先做（一樣近先做後面那段）', () async {
      final env = Env();
      await env.start([pathA, pathB, pathC, pathD]);
      env.controller.focus(2);
      await env.done(0);
      await env.done(1);
      await env.done(2);
      await env.done(3);
      expect(env.started, [pathA, pathC, pathD, pathB]);
    });

    test('播放線移動不打斷正在做的', () async {
      final env = Env();
      await env.start([pathA, pathB, pathC]);
      env.controller.focus(2);
      await pumpEventQueue();
      expect(env.starter.single.cancelCalls, 0);
    });

    test('同一支影片出現好幾段：只做一次', () async {
      final env = Env();
      await env.start([pathA, pathA, pathA]);
      await env.done(0);
      expect(env.started, [pathA]);
    });

    test('打開某一段：那支插隊，被打斷的之後重做', () async {
      final env = Env();
      await env.start([pathA, pathB, pathC]);
      await env.open(2);
      expect(env.starter.jobs[0].cancelCalls, 1);
      expect(env.started, [pathA, pathC]);
      await env.done(1);
      expect(env.started, [pathA, pathC, pathA]);
    });

    test('打開的就是正在做的那支：不重來', () async {
      final env = Env();
      await env.start([pathA, pathB]);
      await env.open(0);
      expect(env.starter.jobs, hasLength(1));
      expect(env.starter.single.cancelCalls, 0);
    });

    test('打開已經做好的：不打斷正在做的', () async {
      final env = Env();
      await env.start([pathA, pathB]);
      await env.done(0);
      await env.open(0);
      expect(env.starter.jobs[1].cancelCalls, 0);
      expect(env.starter.jobs, hasLength(2));
    });

    test('被打斷的舊工作晚回來的結果不會寫進去', () async {
      final env = Env();
      await env.start([pathA, pathB]);
      env.starter.jobs[0].finishOnCancel = false;
      await env.open(1);
      await env.coarseDone(0);
      expect(env.state[pathA]?.set, isNull);
      await env.fineDone(0);
      expect(env.store.log, isNot(contains('mark /t$pathA')));
      expect(env.started.take(2), [pathA, pathB]);
    });

    test('store.open 還沒回來就換別支：舊的不開工', () async {
      final env = Env();
      final gate = env.store.openGate = Completer<void>();
      await env.start([pathA, pathB]);
      await env.open(1);
      gate.complete();
      await pumpEventQueue();
      expect(env.started.first, pathB);
    });

    test('取消時丟錯：只記錄，新的照常', () async {
      final env = Env();
      await env.start([pathA, pathB]);
      env.starter.jobs[0].cancelError = StateError('停不下來');
      await env.open(1);
      expect(env.started, [pathA, pathB]);
    });

    test('匯入新的一支：插隊做它', () async {
      final env = Env();
      await env.start([pathA]);
      await env.pick(pathB);
      expect(env.starter.jobs[0].cancelCalls, 1);
      expect(env.started, [pathA, pathB]);
    });

    test('時間軸清空：停掉、丟掉、整理成空的', () async {
      final env = Env();
      await env.start([pathA, pathB]);
      await env.container.read(timelineControllerProvider.notifier).clear();
      await pumpEventQueue();
      expect(env.starter.single.cancelCalls, 1);
      expect(env.state.videos, isEmpty);
      expect(env.store.pruned.last, isEmpty);
    });

    test('刪掉的段：縮圖留著，復原回來不重做', () async {
      final env = Env();
      await env.start([pathA, pathB]);
      await env.done(0);
      await env.done(1);
      final timeline = env.container.read(timelineControllerProvider.notifier);
      await timeline.remove(0, clip(pathA));
      await pumpEventQueue();
      expect(env.store.pruned.last, contains(pathA));
      await timeline.undo();
      await pumpEventQueue();
      expect(env.started, [pathA, pathB]);
      expect(env.state[pathA]?.settled, isTrue);
    });

    test('開始前先整理：只留時間軸用到的', () async {
      final env = Env();
      await env.start([pathA, pathB]);
      expect(env.store.pruned, [
        {pathA, pathB},
      ]);
    });

    test('時間軸讀不懂：不整理、不做（不知道哪些還在用）', () async {
      final env = Env();
      env.timeline.loadError = StateError('壞掉');
      await env.start([pathA]);
      expect(env.store.pruned, isEmpty);
      expect(env.starter.jobs, isEmpty);
    });

    test('離開剪輯頁：取消工作；回來時繼續', () async {
      final env = Env();
      env.timeline.stored = [clip(pathA)];
      await env.container.read(timelineControllerProvider.notifier).load();
      final screen = env.watch();
      await pumpEventQueue();
      final job = env.starter.single;
      job.finishOnCancel = false;
      screen.close();
      await env.container.pump();
      expect(job.cancelCalls, 1);
      job.coarse.complete(thumbSet(ThumbStage.coarse, 4));
      job.fine.complete(thumbSet(ThumbStage.fine, 72));
      await pumpEventQueue();
      expect(env.store.log, isNot(contains('mark /t$pathA')));

      env.watch();
      await pumpEventQueue();
      expect(env.started, [pathA, pathA]);
    });
  });

  group('匯出時暫停', () {
    test('暫停、繼續交給目前的工作', () async {
      final env = Env();
      await env.start([pathA]);
      await env.controller.pause();
      expect(env.starter.single.pauseCalls, 1);
      expect(env.starter.single.resumeCalls, 0);
      env.controller.resume();
      expect(env.starter.single.resumeCalls, 1);
    });

    test('工作還沒開始就暫停 → 一開始就是暫停的', () async {
      final env = Env();
      final gate = env.store.openGate = Completer<void>();
      await env.start([pathA]);
      expect(env.starter.jobs, isEmpty);
      await env.controller.pause();
      gate.complete();
      await pumpEventQueue();
      expect(env.starter.single.pauseCalls, 1);
    });

    test('工作開始前就繼續了 → 不暫停', () async {
      final env = Env();
      final gate = env.store.openGate = Completer<void>();
      await env.start([pathA]);
      await env.controller.pause();
      env.controller.resume();
      gate.complete();
      await pumpEventQueue();
      expect(env.starter.single.pauseCalls, 0);
    });

    test('沒有影片時暫停、繼續：不出錯', () async {
      final env = Env();
      await env.start();
      await env.controller.pause();
      env.controller.resume();
      expect(env.state.videos, isEmpty);
    });

    test('停不掉 → 完整錯誤放在警告', () async {
      final env = Env();
      await env.start([pathA]);
      env.starter.single.pauseError = const ThumbnailException('停不下 boom');
      await env.controller.pause();
      expect(env.state[pathA]!.warnings.single, contains('停不下 boom'));
    });

    test('暫停中第一段做好照樣顯示', () async {
      final env = Env();
      await env.start([pathA]);
      await env.controller.pause();
      await env.coarseDone();
      expect(env.state[pathA]!.set?.stage, ThumbStage.coarse);
    });
  });

  test('縮圖用方法 2（放正式資料夾）', () {
    final container = ProviderContainer.test();
    expect(container.read(thumbStoreProvider), isA<CachedThumbStore>());
  });
}
