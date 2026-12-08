import 'dart:async';

import 'package:app/ui/import_controller.dart';
import 'package:app/ui/preview_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_preview_player.dart';
import 'fake_video_picker.dart';
import 'fake_trim.dart';

const pathA = '/data/a.mp4';
const pathB = '/data/b.mp4';
const end = Duration(milliseconds: 14378);

Duration ms(int v) => Duration(milliseconds: v);

/// [seekTo] 可以卡住的假播放器。
class SlowSeekPlayer extends FakePreviewPlayer {
  SlowSeekPlayer(super.source);

  Completer<void>? seekGate;
  Object? playError;

  @override
  Future<void> play() async {
    if (playError case final e?) throw e;
    await super.play();
  }

  @override
  Future<void> seekTo(Duration to) async {
    final gate = seekGate;
    seekGate = null;
    if (gate != null) await gate.future;
    await super.seekTo(to);
  }
}

class Env {
  Env() {
    container = ProviderContainer.test(
      overrides: [
        ...trimOverrides(),
        videoPickerProvider.overrideWithValue(
          FakeVideoPicker(() async => next),
        ),
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (args, control) async => throw StateError('不該'),
            onProbe: (args) => okResult(args, probeJson()),
          ),
        ),
        previewPlayerFactoryProvider.overrideWithValue(players.call),
      ],
    );
    container.listen(previewControllerProvider, (_, _) {});
  }

  final players = FakePlayerFactory(SlowSeekPlayer.new);
  late final ProviderContainer container;
  String next = pathA;

  PreviewController get controller =>
      container.read(previewControllerProvider.notifier);
  PreviewReady get ready =>
      container.read(previewControllerProvider) as PreviewReady;
  SlowSeekPlayer get player => players.last as SlowSeekPlayer;

  Future<void> pick([String path = pathA]) async {
    next = path;
    await container.read(importControllerProvider.notifier).pick();
    await pumpEventQueue();
  }

  /// 開好影片、清掉之前的呼叫紀錄。
  Future<void> open({bool playing = false}) async {
    await pick();
    if (playing) await controller.togglePlay();
    player.calls.clear();
  }

  Future<void> drag(List<int> positions) async {
    await controller.startScrub();
    for (final p in positions) {
      controller.scrubTo(ms(p));
    }
    await controller.endScrub();
  }
}

void main() {
  test('1. 暫停中拖：拖的時候不跳，放手才跳一次，保持暫停', () async {
    final env = Env();
    await env.open();
    await env.controller.startScrub();
    env.controller.scrubTo(ms(1000));
    env.controller.scrubTo(ms(5000));
    expect(env.player.calls, isEmpty);
    expect(env.ready.scrub, ms(5000));
    await env.controller.endScrub();
    expect(env.player.calls, ['seek 5000']);
    expect(env.ready.scrub, isNull);
    expect(env.ready.status.isPlaying, isFalse);
  });

  test('2. 播放中拖：先暫停，放手跳過去後繼續播', () async {
    final env = Env();
    await env.open(playing: true);
    await env.drag([5000]);
    expect(env.player.calls, ['pause', 'seek 5000', 'play']);
    expect(env.ready.scrub, isNull);
  });

  test('3. 只點一下（開始、一個位置、結束）：直接跳過去', () async {
    final env = Env();
    await env.open();
    await env.drag([8000]);
    expect(env.ready.status.position, ms(8000));
  });

  test('4. 跳轉還沒完成：縮圖要留著（scrub 還在），完成才清掉', () async {
    final env = Env();
    await env.open();
    final gate = Completer<void>();
    env.player.seekGate = gate;
    await env.controller.startScrub();
    env.controller.scrubTo(ms(5000));
    final done = env.controller.endScrub();
    await pumpEventQueue();
    expect(env.ready.scrub, ms(5000));
    gate.complete();
    await done;
    expect(env.ready.scrub, isNull);
  });

  test('5. 跳轉中又開始拖：舊的結束不能清掉新的，也不播放；最後照原本繼續播', () async {
    final env = Env();
    await env.open(playing: true);
    final gate = Completer<void>();
    env.player.seekGate = gate;
    await env.controller.startScrub();
    env.controller.scrubTo(ms(2000));
    final first = env.controller.endScrub();
    await pumpEventQueue();
    await env.controller.startScrub();
    env.controller.scrubTo(ms(9000));
    gate.complete();
    await first;
    expect(env.ready.scrub, ms(9000));
    expect(env.player.calls, isNot(contains('play')));
    await env.controller.endScrub();
    expect(env.player.calls.last, 'play');
    expect(env.ready.status.position, ms(9000));
  });

  test('6. 放在最結尾：不繼續播（套件在結尾按播放會跳回 0）', () async {
    final env = Env();
    await env.open(playing: true);
    await env.drag([end.inMilliseconds]);
    expect(env.player.calls, ['pause', 'seek 14378']);
    expect(env.ready.ended, isTrue);
  });

  test('7. 超出範圍的位置夾在 0 到總長度', () async {
    final env = Env();
    await env.open();
    await env.controller.startScrub();
    env.controller.scrubTo(ms(-5));
    expect(env.ready.scrub, Duration.zero);
    env.controller.scrubTo(ms(99999));
    expect(env.ready.scrub, end);
  });

  test('8. 沒拖到任何位置就結束：跳回開始拖的地方，播放中的照樣繼續', () async {
    final env = Env();
    await env.open(playing: true);
    env.player.advanceTo(ms(3000));
    await env.controller.startScrub();
    await env.controller.endScrub();
    expect(env.player.calls, ['pause', 'seek 3000', 'play']);
  });

  test('9. 沒開始就 scrubTo／endScrub：忽略', () async {
    final env = Env();
    await env.open();
    env.controller.scrubTo(ms(1000));
    await env.controller.endScrub();
    expect(env.player.calls, isEmpty);
    expect(env.ready.scrub, isNull);
  });

  test('10. 連續 startScrub 兩次：不會忘記原本在播放', () async {
    final env = Env();
    await env.open(playing: true);
    await env.controller.startScrub();
    await env.controller.startScrub();
    env.controller.scrubTo(ms(1000));
    await env.controller.endScrub();
    expect(env.player.calls.last, 'play');
  });

  test('11. 拖動中按播放鍵：忽略', () async {
    final env = Env();
    await env.open();
    await env.controller.startScrub();
    await env.controller.togglePlay();
    expect(env.player.calls, isEmpty);
  });

  test('12. 拖動中切到背景：放手後不播', () async {
    final env = Env();
    await env.open(playing: true);
    await env.controller.startScrub();
    env.controller.scrubTo(ms(1000));
    await env.controller.pauseForBackground();
    await env.controller.endScrub();
    expect(env.player.calls, isNot(contains('play')));
  });

  test('13. 跳轉中切到背景：跳完不播', () async {
    final env = Env();
    await env.open(playing: true);
    final gate = Completer<void>();
    env.player.seekGate = gate;
    await env.controller.startScrub();
    env.controller.scrubTo(ms(1000));
    final done = env.controller.endScrub();
    await pumpEventQueue();
    await env.controller.pauseForBackground();
    gate.complete();
    await done;
    expect(env.player.calls, isNot(contains('play')));
  });

  test('14. 拖動中播放器回報位置：拖到的位置不被蓋掉', () async {
    final env = Env();
    await env.open();
    await env.controller.startScrub();
    env.controller.scrubTo(ms(5000));
    env.player.advanceTo(ms(10));
    expect(env.ready.scrub, ms(5000));
  });

  test('15. 跳轉中換影片：舊的不能播放、不影響新影片', () async {
    final env = Env();
    await env.open(playing: true);
    final old = env.player;
    final gate = Completer<void>();
    old.seekGate = gate;
    await env.controller.startScrub();
    env.controller.scrubTo(ms(5000));
    final done = env.controller.endScrub();
    await pumpEventQueue();
    await env.pick(pathB);
    gate.complete();
    await done;
    expect(old.calls, isNot(contains('play')));
    expect(env.ready.path, pathB);
    expect(env.ready.scrub, isNull);
    expect(env.player.calls, isNot(contains('play')));
  });

  test('16. 拖動中換影片後，新影片可以正常拖，不沿用舊的「要繼續播」', () async {
    final env = Env();
    await env.open(playing: true);
    await env.controller.startScrub();
    await env.pick(pathB);
    env.player.calls.clear();
    await env.controller.endScrub();
    expect(env.player.calls, isEmpty);
    await env.drag([1000]);
    expect(env.player.calls, ['seek 1000']);
  });

  test('17. 開始拖時暫停失敗、跳轉失敗、繼續播失敗：完整錯誤', () async {
    for (final step in ['pause', 'seek', 'play']) {
      final env = Env();
      await env.open(playing: true);
      final player = env.player;
      if (step == 'pause') player.controlError = StateError('boom $step');
      await env.controller.startScrub();
      env.controller.scrubTo(ms(1000));
      if (step == 'seek') player.controlError = StateError('boom $step');
      if (step == 'play') player.playError = StateError('boom $step');
      await env.controller.endScrub();
      final state = env.container.read(previewControllerProvider);
      expect(state, isA<PreviewFailed>(), reason: step);
      expect((state as PreviewFailed).message, contains('boom $step'));
      expect(player.closed, isTrue, reason: step);
    }
  });

  test('18. 還沒有影片時拖：忽略', () async {
    final env = Env();
    await env.controller.startScrub();
    env.controller.scrubTo(ms(1));
    await env.controller.endScrub();
    expect(env.players.created, isEmpty);
  });
}
