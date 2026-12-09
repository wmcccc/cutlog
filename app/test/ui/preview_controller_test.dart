import 'dart:async';

import 'package:app/logic/clip.dart';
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

/// 一個測試用的環境：假相簿、假 ffprobe、假播放器。
class Env {
  Env({FakePlayerFactory? players, String? json})
    : players = players ?? FakePlayerFactory() {
    picker = FakeVideoPicker(() async => next);
    final runner = FakeMediaRunner(
      onFfmpeg: (args, control) async => throw StateError('不該執行 FFmpeg'),
      onProbe: (args) => probeFails
          ? failedResult(args, output: 'probe boom')
          : okResult(args, json ?? probeJson()),
    );
    container = ProviderContainer.test(
      overrides: [
        ...trimOverrides(),
        videoPickerProvider.overrideWithValue(picker),
        mediaRunnerProvider.overrideWithValue(runner),
        previewPlayerFactoryProvider.overrideWithValue(this.players.call),
      ],
    );
    // 讓預覽 controller 開始跟著匯入狀態走
    container.listen(previewControllerProvider, (_, _) {});
  }

  final FakePlayerFactory players;
  late final FakeVideoPicker picker;
  late final ProviderContainer container;
  String? next;
  bool probeFails = false;

  PreviewState get state => container.read(previewControllerProvider);
  PreviewController get controller =>
      container.read(previewControllerProvider.notifier);

  /// 選 [path]（null = 按取消），等到事情都做完。
  Future<void> pick(String? path) async {
    next = path;
    await container.read(importControllerProvider.notifier).pick();
    await pumpEventQueue();
  }
}

void expectFailed(PreviewState state, List<String> keywords) {
  expect(
    state,
    isA<PreviewFailed>().having(
      (s) => s.message,
      'message',
      allOf([for (final k in keywords) contains(k)]),
    ),
  );
}

void main() {
  group('A. 開啟', () {
    test('1. 還沒選影片 → 沒有預覽', () {
      final env = Env();
      expect(env.state, isA<PreviewNone>());
      expect(env.players.created, isEmpty);
    });

    test('2. 選到影片 → 開啟中 → 準備好，停在第一格、不自動播', () async {
      final gate = Completer<void>();
      final env = Env(
        players: FakePlayerFactory((s) => FakePreviewPlayer(s, openGate: gate)),
      );
      await env.pick(pathA);
      expect(env.state, isA<PreviewOpening>());
      gate.complete();
      await pumpEventQueue();
      final state = env.state as PreviewReady;
      expect(state.path, pathA);
      expect(state.status.position, Duration.zero);
      expect(state.status.isPlaying, isFalse);
      expect(env.players.last.calls, ['open']);
    });

    test('3. 路徑有中文、空白 → 原封不動交給播放器', () async {
      final env = Env();
      await env.pick('/data/我的 影片.mp4');
      expect(env.players.last.source, '/data/我的 影片.mp4');
    });

    test('4. 選的時候按取消 → 不開播放器', () async {
      final env = Env();
      await env.pick(null);
      expect(env.state, isA<PreviewNone>());
      expect(env.players.created, isEmpty);
    });

    test('5. ffprobe 失敗 → 不開播放器', () async {
      final env = Env()..probeFails = true;
      await env.pick(pathA);
      expect(env.state, isA<PreviewNone>());
      expect(env.players.created, isEmpty);
    });
  });

  group('B. 開不了要顯示完整錯誤', () {
    test('6. 開啟丟例外 → 失敗，含路徑和例外內容，播放器被關掉', () async {
      final env = Env(
        players: FakePlayerFactory(
          (s) => FakePreviewPlayer(s, openError: Exception('Source error 42')),
        ),
      );
      await env.pick(pathA);
      expectFailed(env.state, [pathA, 'Source error 42']);
      expect(env.players.last.closed, isTrue);
    });

    test('7. 程式錯誤（不是 Exception）→ 失敗，含 stack trace', () async {
      final env = Env(
        players: FakePlayerFactory(
          (s) => FakePreviewPlayer(s, openError: StateError('bug')),
        ),
      );
      await env.pick(pathA);
      expectFailed(env.state, [pathA, 'bug', 'preview_controller']);
    });

    test('8. 開好了但播放器回報錯誤 → 失敗', () async {
      final env = Env(
        players: FakePlayerFactory(
          (s) => FakePreviewPlayer(s)..error = '解碼器壞了',
        ),
      );
      await env.pick(pathA);
      expectFailed(env.state, [pathA, '解碼器壞了']);
    });

    test('9. 開好了但畫面寬或高是 0 → 失敗，不猜比例', () async {
      final env = Env(
        players: FakePlayerFactory((s) => FakePreviewPlayer(s, height: 0)),
      );
      await env.pick(pathA);
      expectFailed(env.state, [pathA, '畫面大小', '1920', '0']);
    });

    test('10. 播放中途出錯 → 失敗，含錯誤內容', () async {
      final env = Env();
      await env.pick(pathA);
      await env.controller.togglePlay();
      env.players.last.fail('MediaCodec 掛了');
      expectFailed(env.state, [pathA, 'MediaCodec 掛了']);
    });

    test('11. 按播放時丟例外 → 失敗，含例外內容', () async {
      final env = Env();
      await env.pick(pathA);
      env.players.last.controlError = Exception('play boom');
      await env.controller.togglePlay();
      expectFailed(env.state, [pathA, 'play boom']);
    });
  });

  group('C. 播放、暫停', () {
    test('12. 播放 → 暫停 → 播放', () async {
      final env = Env();
      await env.pick(pathA);
      await env.controller.togglePlay();
      expect((env.state as PreviewReady).status.isPlaying, isTrue);
      await env.controller.togglePlay();
      expect((env.state as PreviewReady).status.isPlaying, isFalse);
      await env.controller.togglePlay();
      expect((env.state as PreviewReady).status.isPlaying, isTrue);
    });

    test('13. 連按 20 下 → 最後是暫停（偶數次）', () async {
      final env = Env();
      await env.pick(pathA);
      for (var i = 0; i < 20; i++) {
        await env.controller.togglePlay();
      }
      expect((env.state as PreviewReady).status.isPlaying, isFalse);
      expect(env.players.last.calls.where((c) => c == 'play').length, 10);
    });

    test('14. 位置更新會反映在狀態', () async {
      final env = Env();
      await env.pick(pathA);
      env.players.last.advanceTo(const Duration(milliseconds: 3250));
      expect(
        (env.state as PreviewReady).status.position,
        const Duration(milliseconds: 3250),
      );
    });

    test('15. 播到結尾 → 算「播完」；再按播放 → 從頭播', () async {
      final env = Env();
      await env.pick(pathA);
      final player = env.players.last;
      player.advanceTo(player.duration, playing: false);
      expect((env.state as PreviewReady).ended, isTrue);
      await env.controller.togglePlay();
      expect(player.calls, containsAllInOrder(['seek 0', 'play']));
      expect((env.state as PreviewReady).ended, isFalse);
    });

    test('16. 開啟中按播放 → 忽略', () async {
      final gate = Completer<void>();
      final env = Env(
        players: FakePlayerFactory((s) => FakePreviewPlayer(s, openGate: gate)),
      );
      await env.pick(pathA);
      await env.controller.togglePlay();
      expect(env.players.last.calls, ['open']);
      gate.complete();
      await pumpEventQueue();
      expect((env.state as PreviewReady).status.isPlaying, isFalse);
    });

    test('17. 沒有預覽時按播放 → 不出錯', () async {
      final env = Env();
      await env.controller.togglePlay();
      expect(env.state, isA<PreviewNone>());
    });

    test('18. app 切到背景 → 播放中的會暫停；回來後保持暫停', () async {
      final env = Env();
      await env.pick(pathA);
      await env.controller.togglePlay();
      await env.controller.pause();
      expect((env.state as PreviewReady).status.isPlaying, isFalse);
    });

    test('19. 沒在播時切到背景 → 不叫暫停', () async {
      final env = Env();
      await env.pick(pathA);
      await env.controller.pause();
      expect(env.players.last.calls, ['open']);
    });
  });

  group('D. 換影片', () {
    test('20. A 播放中選 B → A 被關掉，顯示 B', () async {
      final env = Env();
      await env.pick(pathA);
      await env.controller.togglePlay();
      final a = env.players.last;
      await env.pick(pathB);
      expect(a.closed, isTrue);
      expect((env.state as PreviewReady).path, pathB);
      expect(env.players.last.closed, isFalse);
    });

    test('21. A 還在開啟時選了 B，A 晚一點才開好 → A 被關掉，不蓋掉 B', () async {
      final gateA = Completer<void>();
      final env = Env(
        players: FakePlayerFactory(
          (s) => FakePreviewPlayer(s, openGate: s == pathA ? gateA : null),
        ),
      );
      await env.pick(pathA);
      expect(env.state, isA<PreviewOpening>());
      await env.pick(pathB);
      expect((env.state as PreviewReady).path, pathB);
      gateA.complete();
      await pumpEventQueue();
      expect((env.state as PreviewReady).path, pathB);
      expect(env.players.created.first.closed, isTrue);
    });

    test('22. A 還在開啟時選了 B，A 晚一點開失敗 → 不蓋掉 B', () async {
      final gateA = Completer<void>();
      final env = Env(
        players: FakePlayerFactory(
          (s) => s == pathA
              ? FakePreviewPlayer(s, openGate: gateA, openError: Exception('A'))
              : FakePreviewPlayer(s),
        ),
      );
      await env.pick(pathA);
      await env.pick(pathB);
      gateA.complete();
      await pumpEventQueue();
      expect((env.state as PreviewReady).path, pathB);
    });

    test('23. 已經有 A，選 B 時 ffprobe 失敗 → A 被關掉，不留著 A', () async {
      final env = Env();
      await env.pick(pathA);
      env.probeFails = true;
      await env.pick(pathB);
      expect(env.players.single.closed, isTrue);
      expect(env.state, isA<PreviewNone>());
    });

    test('24. 已經有 A，選的時候按取消 → A 不變', () async {
      final env = Env();
      await env.pick(pathA);
      await env.pick(null);
      expect(env.players.single.closed, isFalse);
      expect((env.state as PreviewReady).path, pathA);
    });

    test('25. 連續換 10 支 → 舊的全部被關掉，只剩最後一支開著', () async {
      final env = Env();
      for (var i = 0; i < 10; i++) {
        await env.pick('/data/$i.mp4');
      }
      expect(env.players.created.length, 10);
      expect(
        env.players.created.where((p) => !p.closed).single.source,
        '/data/9.mp4',
      );
    });

    test('26. 舊播放器 A 換掉後才發出更新 → 不影響 B', () async {
      final env = Env();
      await env.pick(pathA);
      final a = env.players.last;
      await env.pick(pathB);
      a.fail('A 的遲到錯誤');
      expect((env.state as PreviewReady).path, pathB);
    });

    test('27. 關舊播放器時丟錯 → 不當掉，照樣開 B', () async {
      final env = Env(
        players: FakePlayerFactory(
          (s) => FakePreviewPlayer(
            s,
            closeError: s == pathA ? Exception('close boom') : null,
          ),
        ),
      );
      await env.pick(pathA);
      await env.pick(pathB);
      expect((env.state as PreviewReady).path, pathB);
    });
  });

  group('F. 補充（重新檢查後加的）', () {
    test('30. controller 建立時已經選好影片 → 直接開那一支', () async {
      final env = Env();
      await env.pick(pathA);
      // 用新的 container 模擬「預覽晚一點才被用到」
      final players = FakePlayerFactory();
      final c = ProviderContainer.test(
        overrides: [
          ...trimOverrides(),
          importControllerProvider.overrideWithBuild(
            (ref, notifier) => ImportLoaded(
              path: pathA,
              info: (env.container.read(
                importControllerProvider,
              ) as ImportLoaded).info,
              clip: const Clip(file: pathA, start: 0, end: 864),
              index: 0,
            ),
          ),
          previewPlayerFactoryProvider.overrideWithValue(players.call),
        ],
      );
      expect(c.read(previewControllerProvider), isA<PreviewOpening>());
      await pumpEventQueue();
      expect((c.read(previewControllerProvider) as PreviewReady).path, pathA);
      expect(players.created.length, 1);
    });

    test('31. 按暫停時丟例外 → 失敗，含例外內容', () async {
      final env = Env();
      await env.pick(pathA);
      await env.controller.togglePlay();
      env.players.last.controlError = Exception('pause boom');
      await env.controller.togglePlay();
      expectFailed(env.state, [pathA, 'pause boom']);
      expect(env.players.last.closed, isTrue);
    });

    test('32. 播完後跳回開頭時丟例外 → 失敗', () async {
      final env = Env();
      await env.pick(pathA);
      final player = env.players.last;
      player.advanceTo(player.duration, playing: false);
      player.controlError = Exception('seek boom');
      await env.controller.togglePlay();
      expectFailed(env.state, [pathA, 'seek boom']);
    });

    test('33. 位置超過總長（播放器多報一點）→ 也算播完', () async {
      final env = Env();
      await env.pick(pathA);
      final player = env.players.last;
      player.advanceTo(
        player.duration + const Duration(milliseconds: 30),
        playing: false,
      );
      expect((env.state as PreviewReady).ended, isTrue);
    });

    test('34. 總長是 0 → 不算播完（避免一直跳回開頭）', () async {
      final env = Env(
        players: FakePlayerFactory(
          (s) => FakePreviewPlayer(s, duration: Duration.zero),
        ),
      );
      await env.pick(pathA);
      expect((env.state as PreviewReady).ended, isFalse);
    });

    test('35. 出錯後再選別支 → 能正常開', () async {
      final env = Env(
        players: FakePlayerFactory(
          (s) => FakePreviewPlayer(
            s,
            openError: s == pathA ? Exception('A 壞了') : null,
          ),
        ),
      );
      await env.pick(pathA);
      expect(env.state, isA<PreviewFailed>());
      await env.pick(pathB);
      expect((env.state as PreviewReady).path, pathB);
    });

    test('36. 同一個路徑選兩次 → 開新的、舊的關掉', () async {
      final env = Env();
      await env.pick(pathA);
      await env.pick(pathA);
      expect(env.players.created.length, 2);
      expect(env.players.created.first.closed, isTrue);
      expect(env.players.created.last.closed, isFalse);
    });

    test('37. A 開啟中，選 B 時 ffprobe 失敗 → A 開好後被關掉，沒有預覽', () async {
      final gateA = Completer<void>();
      final env = Env(
        players: FakePlayerFactory(
          (s) => FakePreviewPlayer(s, openGate: gateA),
        ),
      );
      await env.pick(pathA);
      env.probeFails = true;
      await env.pick(pathB);
      gateA.complete();
      await pumpEventQueue();
      expect(env.state, isA<PreviewNone>());
      expect(env.players.single.closed, isTrue);
    });

    test('38. 出錯後按播放 → 不出錯、不叫播放器', () async {
      final env = Env();
      await env.pick(pathA);
      env.players.last.fail('壞了');
      final before = env.players.last.calls.length;
      await env.controller.togglePlay();
      expect(env.players.last.calls.length, before);
      expect(env.state, isA<PreviewFailed>());
    });

    test('39. 切到背景時暫停丟例外 → 失敗，含例外內容', () async {
      final env = Env();
      await env.pick(pathA);
      await env.controller.togglePlay();
      env.players.last.controlError = Exception('bg boom');
      await env.controller.pause();
      expectFailed(env.state, [pathA, 'bg boom']);
    });

    test('40. 畫面大小有小數 → 錯誤訊息照實顯示', () async {
      final env = Env(
        players: FakePlayerFactory(
          (s) => FakePreviewPlayer(s, width: 0.5, height: 0),
        ),
      );
      await env.pick(pathA);
      expectFailed(env.state, ['0.5']);
    });
  });

  group('E. 被關掉', () {
    test('28. 整個 controller 被丟掉 → 播放器被關掉', () async {
      final env = Env();
      await env.pick(pathA);
      env.container.dispose();
      await pumpEventQueue();
      expect(env.players.single.closed, isTrue);
    });

    test('29. 開啟途中被丟掉 → 開好後播放器被關掉、不丟例外', () async {
      final gate = Completer<void>();
      final env = Env(
        players: FakePlayerFactory((s) => FakePreviewPlayer(s, openGate: gate)),
      );
      await env.pick(pathA);
      env.container.dispose();
      gate.complete();
      await pumpEventQueue();
      expect(env.players.single.closed, isTrue);
    });
  });
}
