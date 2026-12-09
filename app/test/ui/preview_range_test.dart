import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/preview_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:app/ui/trim_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_preview_player.dart';
import 'fake_trim.dart';
import 'fake_video_picker.dart';

const pathA = '/data/a.mp4';

Duration ms(int v) => Duration(milliseconds: v);

/// 影片：ffprobe 14.400 秒（864 格），假播放器 14.378 秒。
class Env {
  Env({
    Clip? restored,
    this.playerLength = const Duration(milliseconds: 14400),
  }) {
    final store = FakeTimelineStore();
    if (restored != null) store.stored = [restored];
    players = FakePlayerFactory(
      (source) => FakePreviewPlayer(source, duration: playerLength),
    );
    container = ProviderContainer.test(
      overrides: [
        videoPickerProvider.overrideWithValue(
          FakeVideoPicker(() async => pathA),
        ),
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (a, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => okResult(args, probeJson()),
          ),
        ),
        previewPlayerFactoryProvider.overrideWithValue(players.call),
        ...trimOverrides(store: store),
      ],
    );
    container.listen(previewControllerProvider, (_, _) {});
  }

  final Duration playerLength;
  late final FakePlayerFactory players;
  late final ProviderContainer container;

  FakePreviewPlayer get player => players.single;
  PreviewController get preview =>
      container.read(previewControllerProvider.notifier);
  TrimController get trim => container.read(trimControllerProvider.notifier);

  Future<void> pick() async {
    await container.read(importControllerProvider.notifier).pick();
    await pumpEventQueue();
  }

  Future<void> restore() async {
    await container.read(timelineControllerProvider.notifier).load();
    await container.read(importControllerProvider.notifier).open(0);
    await pumpEventQueue();
  }

  /// 選好影片，剪點設成 2～10 秒，然後把呼叫紀錄清掉。
  Future<void> ready2to10() async {
    await pick();
    await trim.setStart(ms(2000));
    await trim.setEnd(ms(10000));
    player.calls.clear();
  }

  Future<void> press() async {
    await preview.togglePlay();
    await pumpEventQueue();
  }

  Future<void> advance(int to, {bool? playing}) async {
    player.advanceTo(ms(to), playing: playing);
    await pumpEventQueue();
  }
}

void main() {
  group('按播放', () {
    test('位置在範圍前面 → 先跳到開頭', () async {
      final env = Env();
      await env.ready2to10();

      await env.press();

      expect(env.player.calls, ['seek 2000', 'play']);
    });

    test('在範圍內 → 從目前位置播', () async {
      final env = Env();
      await env.ready2to10();
      env.player.position = ms(5000);

      await env.press();

      expect(env.player.calls, ['play']);
    });

    test('剛好在開頭 → 直接播；剛好在結尾 → 回開頭', () async {
      final env = Env();
      await env.ready2to10();
      env.player.position = ms(2000);
      await env.press();
      expect(env.player.calls, ['play']);

      await env.press(); // 暫停
      env.player.position = ms(10000);
      env.player.calls.clear();
      await env.press();
      expect(env.player.calls, ['seek 2000', 'play']);
    });

    test('在範圍後面 → 回開頭', () async {
      final env = Env();
      await env.ready2to10();
      env.player.position = ms(12000);

      await env.press();

      expect(env.player.calls, ['seek 2000', 'play']);
    });
  });

  group('播到結尾', () {
    test('超過結尾 → 暫停並跳回開頭，只做一次', () async {
      final env = Env();
      await env.ready2to10();
      await env.press();
      env.player.calls.clear();

      await env.advance(9999);
      expect(env.player.calls, isEmpty);
      await env.advance(10090);

      expect(env.player.calls, ['pause', 'seek 2000']);
      expect(env.player.position, ms(2000));
      expect(env.player.isPlaying, isFalse);
    });

    test('剛好等於結尾也停', () async {
      final env = Env();
      await env.ready2to10();
      await env.press();
      env.player.calls.clear();

      await env.advance(10000);

      expect(env.player.calls, ['pause', 'seek 2000']);
    });

    test('結尾就是影片結尾，播放器自己先停下 → 一樣跳回開頭', () async {
      final env = Env();
      await env.pick();
      await env.trim.setStart(ms(2000));
      env.player.position = ms(2000);
      await env.press();
      env.player.calls.clear();

      await env.advance(14400, playing: false);

      expect(env.player.calls, ['pause', 'seek 2000']);
    });

    test('播放器比 ffprobe 短，播到底也跳回開頭', () async {
      final env = Env(playerLength: ms(14300));
      await env.pick();
      await env.press();
      env.player.calls.clear();

      await env.advance(14300, playing: false);

      expect(env.player.calls, ['pause', 'seek 0']);
    });

    test('暫停中位置在結尾後面（拖過去的）→ 不拉回來', () async {
      final env = Env();
      await env.ready2to10();

      await env.advance(12000);

      expect(env.player.calls, isEmpty);
    });

    test('使用者按暫停後，位置再更新到結尾後 → 不動', () async {
      final env = Env();
      await env.ready2to10();
      await env.press();
      await env.press();
      env.player.calls.clear();

      await env.advance(10050);

      expect(env.player.calls, isEmpty);
    });

    test('切到背景暫停後 → 不動', () async {
      final env = Env();
      await env.ready2to10();
      await env.press();
      await env.preview.pause();
      env.player.calls.clear();

      await env.advance(10050);

      expect(env.player.calls, isEmpty);
    });

    test('跳回開頭失敗 → 完整錯誤', () async {
      final env = Env();
      await env.ready2to10();
      await env.press();
      env.player.controlError = StateError('seek 壞了');

      await env.advance(10050);

      expect(
        env.container.read(previewControllerProvider),
        isA<PreviewFailed>().having(
          (s) => s.message,
          'message',
          contains('seek 壞了'),
        ),
      );
    });
  });

  group('播放中改剪點', () {
    test('新的結尾已經過了 → 馬上停、回開頭', () async {
      final env = Env();
      await env.ready2to10();
      await env.press();
      await env.advance(8000);
      env.player.calls.clear();

      await env.trim.setEnd(ms(7000));
      await pumpEventQueue();

      expect(env.player.calls, ['pause', 'seek 2000']);
    });

    test('新的結尾還沒到 → 繼續播', () async {
      final env = Env();
      await env.ready2to10();
      await env.press();
      await env.advance(5000);
      env.player.calls.clear();

      await env.trim.setEnd(ms(7000));
      await pumpEventQueue();

      expect(env.player.calls, isEmpty);
    });
  });

  group('暫停（匯出時）碰到還沒做完的跳轉', () {
    test('按播放正在跳到開頭，這時暫停 → 跳完不播', () async {
      final env = Env();
      await env.ready2to10();
      final gate = env.player.seekGates[2000] = Completer<void>();
      final playing = env.preview.togglePlay();

      await env.preview.pause();
      gate.complete();
      await playing;

      expect(env.player.calls, ['seek 2000']);
      expect(env.player.isPlaying, isFalse);
    });

    test('拖動放手後正在跳回開頭，這時暫停 → 不播，縮圖照樣收掉', () async {
      final env = Env();
      await env.ready2to10();
      await env.press();
      final gate = env.player.seekGates[2000] = Completer<void>();
      env.player.calls.clear();
      await env.preview.startScrub();
      env.preview.scrubTo(ms(12000));
      final released = env.preview.endScrub();
      await pumpEventQueue();

      await env.preview.pause();
      gate.complete();
      await released;

      expect(env.player.calls, ['pause', 'seek 12000', 'seek 2000']);
      expect(
        (env.container.read(previewControllerProvider) as PreviewReady).scrub,
        isNull,
      );
    });
  });

  group('拖動', () {
    test('播放中拖到範圍外放手 → 從開頭繼續播', () async {
      final env = Env();
      await env.ready2to10();
      await env.press();
      env.player.calls.clear();

      await env.preview.startScrub();
      env.preview.scrubTo(ms(12000));
      await env.preview.endScrub();
      await pumpEventQueue();

      expect(env.player.calls, ['pause', 'seek 12000', 'seek 2000', 'play']);
    });

    test('播放中拖到範圍內放手 → 從那裡播，到結尾照樣停', () async {
      final env = Env();
      await env.ready2to10();
      await env.press();
      await env.preview.startScrub();
      env.preview.scrubTo(ms(5000));
      await env.preview.endScrub();
      env.player.calls.clear();

      await env.advance(10010);

      expect(env.player.calls, ['pause', 'seek 2000']);
    });

    test('暫停時拖到範圍外 → 停在那裡（要拿來設剪點）', () async {
      final env = Env();
      await env.ready2to10();

      await env.preview.startScrub();
      env.preview.scrubTo(ms(12000));
      await env.preview.endScrub();
      await pumpEventQueue();

      expect(env.player.position, ms(12000));
      expect(env.player.isPlaying, isFalse);
    });
  });

  group('開 app 讀回', () {
    test('開頭不是 0 → 開好後跳到開頭、不自動播', () async {
      final env = Env(restored: const Clip(file: pathA, start: 120, end: 600));

      await env.restore();

      expect(env.player.calls, ['open', 'seek 2000']);
      expect(env.player.isPlaying, isFalse);
    });

    test('開頭是 0 → 不用跳', () async {
      final env = Env(restored: const Clip(file: pathA, start: 0, end: 600));

      await env.restore();

      expect(env.player.calls, ['open']);
    });
  });
}
