import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/sequence_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_audio_focus.dart';
import 'fake_export.dart';
import 'fake_preview_player.dart';
import 'fake_trim.dart';
import 'fake_video_picker.dart';

// 兩段各 3 秒
const clips = [
  Clip(file: '/a.mp4', start: 0, end: 180),
  Clip(file: '/b.mp4', start: 0, end: 180),
];

void main() {
  late FakeTimelineStore store;
  late FakePlayerFactory players;
  late FakeAudioFocus focus;
  late ProviderContainer container;
  late ProviderSubscription<SequenceState> screen;
  String? picked;

  setUp(() {
    store = FakeTimelineStore()..stored = clips;
    players = FakePlayerFactory();
    focus = FakeAudioFocus();
    picked = null;
  });

  SequenceState state() => container.read(sequenceControllerProvider);
  SequenceController controller() =>
      container.read(sequenceControllerProvider.notifier);
  ImportController import() =>
      container.read(importControllerProvider.notifier);

  Future<void> start() async {
    container = ProviderContainer(
      overrides: [
        ...trimOverrides(
          store: store,
          readyTimeline: false,
          sequencePlayers: players,
          focus: focus,
        ),
        fakeExport(),
        videoPickerProvider.overrideWithValue(
          FakeVideoPicker(() async => picked),
        ),
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (a, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => okResult(args, probeJson()),
          ),
        ),
        sequenceAfterFrameProvider.overrideWithValue(() async {}),
      ],
    );
    addTearDown(container.dispose);
    screen = container.listen(sequenceControllerProvider, (_, _) {});
    await container.read(timelineControllerProvider.notifier).load();
    await pumpEventQueue();
  }

  FakePreviewPlayer playing(String source) =>
      players.created.lastWhere((p) => p.source == source && !p.closed);

  test('時間軸讀好就開起來停在開頭；沒要聲音焦點', () async {
    await start();
    expect(state().player, isNotNull);
    expect(state().frame, 0);
    expect(state().totalFrames, 360);
    expect(state().playing, isFalse);
    expect(state().aspect, 1920 / 1080);
    expect(focus.calls, isEmpty);
  });

  test('沒有片段：不開播放器', () async {
    store.stored = [];
    await start();
    expect(state().player, isNull);
    expect(players.created, isEmpty);
  });

  test('存的剪點不合理：顯示哪一段，不開播放器', () async {
    for (final bad in const [
      Clip(file: '/x.mp4', start: 30, end: 30),
      Clip(file: '/x.mp4', start: -1, end: 30),
    ]) {
      store.stored = [clips.first, bad];
      await start();
      expect(state().player, isNull);
      expect(state().notice, contains('第 2 段'));
    }
    expect(players.created, isEmpty);
  });

  test('播放：先要焦點再播；時鐘一直推進；暫停放掉焦點', () async {
    await start();
    await controller().toggle();
    expect(focus.calls, ['request']);
    expect(state().playing, isTrue);
    expect(playing('/a.mp4').isPlaying, isTrue);

    playing('/a.mp4').position = const Duration(seconds: 1);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(state().frame, 60);

    await controller().toggle();
    expect(state().playing, isFalse);
    expect(playing('/a.mp4').isPlaying, isFalse);
    expect(focus.calls.last, 'release');
  });

  test('播到最後自己停：焦點放掉、按鈕回到播放', () async {
    store.stored = [clips.first];
    await start();
    await controller().toggle();
    playing('/a.mp4').position = const Duration(seconds: 3);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(state().playing, isFalse);
    expect(state().frame, 180);
    expect(focus.calls.last, 'release');
  });

  test('系統不給焦點（通話中）：不播，說明原因', () async {
    await start();
    focus.granted = false;
    await controller().toggle();
    expect(state().playing, isFalse);
    expect(playing('/a.mp4').isPlaying, isFalse);
    expect(state().notice, contains('不能播放'));

    focus.granted = true;
    await controller().toggle();
    expect(state().playing, isTrue);
    expect(state().notice, isNull);
    await controller().pause();
  });

  test('要焦點本身出錯：照樣播，顯示完整錯誤', () async {
    await start();
    focus.requestError = StateError('原生壞了');
    await controller().toggle();
    expect(state().playing, isTrue);
    expect(state().notice, contains('原生壞了'));
    await controller().pause();
  });

  test('焦點被拿走：暫停', () async {
    await start();
    await controller().toggle();
    focus.lost!();
    await pumpEventQueue();
    expect(state().playing, isFalse);
    expect(playing('/a.mp4').isPlaying, isFalse);
  });

  test('等焦點時按了暫停（切到背景）：不會播起來', () async {
    await start();
    final gate = focus.requestGate = Completer<void>();
    final toggling = controller().toggle();
    final pausing = controller().pause();
    gate.complete();
    await Future.wait([toggling, pausing]);
    expect(state().playing, isFalse);
    expect(playing('/a.mp4').isPlaying, isFalse);
    expect(focus.calls.last, 'release');
  });

  test('拖動：播放中先暫停，拖的時候不叫播放器跳，放手跳過去停住', () async {
    await start();
    await controller().toggle();
    await controller().startScrub();
    expect(state().playing, isFalse);
    final a = playing('/a.mp4');
    final seeks = a.calls.where((c) => c.startsWith('seek')).length;

    controller().scrubTo(90);
    controller().scrubTo(240);
    expect(state().scrub, 240);
    expect(state().shownFrame, 240);
    expect(a.calls.where((c) => c.startsWith('seek')).length, seeks);

    await controller().endScrub();
    expect(state().scrub, isNull);
    expect(state().frame, 240);
    expect(state().playing, isFalse);
    expect(playing('/b.mp4').position, const Duration(seconds: 1));
  });

  test('拖超出範圍：夾在 0 到結尾', () async {
    await start();
    await controller().startScrub();
    controller().scrubTo(-50);
    expect(state().scrub, 0);
    controller().scrubTo(9999);
    expect(state().scrub, 360);
    await controller().endScrub();
    expect(state().frame, 360);
  });

  test('拖動中按播放沒有作用', () async {
    await start();
    await controller().startScrub();
    await controller().toggle();
    expect(state().playing, isFalse);
    expect(focus.calls, isNot(contains('request')));
  });

  test('放手還在跳的時候又開始拖：舊的跳完不能收掉新的拖動', () async {
    await start();
    final gate = Completer<void>();
    playing('/a.mp4').seekGates[1000] = gate;
    await controller().startScrub();
    controller().scrubTo(60);
    final first = controller().endScrub();
    await pumpEventQueue();
    // 畫面上的狀態馬上就換了；收尾排在舊的跳轉後面
    final again = controller().startScrub();
    controller().scrubTo(90);
    gate.complete();
    await Future.wait([first, again]);
    expect(state().scrub, 90);
    await controller().endScrub();
    expect(state().frame, 90);
    expect(state().scrub, isNull);
  });

  test('沒開始拖就放手、沒開始拖就移動：什麼都不做', () async {
    await start();
    controller().scrubTo(100);
    await controller().endScrub();
    expect(state().frame, 0);
    expect(state().scrub, isNull);
  });

  test('打開某一段：整條的播放器全部關掉、放掉焦點；回整條停在原位置', () async {
    await start();
    await controller().startScrub();
    controller().scrubTo(240);
    await controller().endScrub();
    await controller().toggle();

    await import().open(0);
    await pumpEventQueue();
    expect(state().player, isNull);
    expect(state().playing, isFalse);
    expect(players.created.every((p) => p.closed), isTrue);
    expect(focus.calls.last, 'release');

    import().reset();
    await pumpEventQueue();
    expect(state().frame, 240);
    expect(playing('/b.mp4').position, const Duration(seconds: 1));
  });

  test('開相簿時整條留著；按取消不重開', () async {
    await start();
    final count = players.created.length;
    await import().pick();
    await pumpEventQueue();
    expect(players.created.length, count);
    expect(state().player, isNotNull);
  });

  test('時間軸變了（多一段）：用新的重開，位置不變', () async {
    await start();
    await controller().startScrub();
    controller().scrubTo(200);
    await controller().endScrub();
    final old = state().player;

    await container
        .read(timelineControllerProvider.notifier)
        .append(const Clip(file: '/c.mp4', start: 0, end: 60));
    await pumpEventQueue();
    expect(state().player, isNot(same(old)));
    expect(state().totalFrames, 420);
    expect(state().frame, 200);
  });

  test('時間軸清空：關掉', () async {
    await start();
    await container.read(timelineControllerProvider.notifier).clear();
    await pumpEventQueue();
    expect(state().player, isNull);
    expect(players.created.every((p) => p.closed), isTrue);
  });

  test('離開剪輯頁（沒人看了）：播放器全部關掉、放掉焦點', () async {
    await start();
    await controller().toggle();
    screen.close();
    await container.pump();
    await pumpEventQueue();
    expect(players.created.every((p) => p.closed), isTrue);
    expect(focus.calls.last, 'release');
    expect(focus.lost, isNull);
  });
}
