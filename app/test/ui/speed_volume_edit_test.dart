import 'package:app/logic/clip.dart';
import 'package:app/main.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/preview_controller.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';
import '../media/fake_media_runner.dart';
import 'fake_camera_app.dart';
import 'fake_export.dart';
import 'fake_preview_player.dart';
import 'fake_thumbs.dart';
import 'fake_trim.dart';

late FakeTimelineStore store;
late FakePlayerFactory players;

Future<void> openApp(
  WidgetTester tester, {
  List<Clip> clips = const [
    Clip(file: '/data/a.mp4', start: 0, end: 300),
    Clip(file: '/data/b.mp4', start: 60, end: 600),
  ],
  bool audio = true,
}) async {
  store = FakeTimelineStore()..stored = clips;
  players = FakePlayerFactory(
    (s) => FakePreviewPlayer(s, duration: const Duration(milliseconds: 14400)),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (args, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => okResult(args, probeJson(audio: audio)),
          ),
        ),
        previewPlayerFactoryProvider.overrideWithValue(players.call),
        thumbStoreProvider.overrideWithValue(FakeThumbStore()),
        thumbStarterProvider.overrideWithValue(FakeThumbStarter().call),
        ...trimOverrides(
          store: store,
          content: FakeContentVideos(),
          readyTimeline: false,
        ),
        fakeExport(),
        ...cameraOverrides(),
      ],
      child: const MainApp(),
    ),
  );
  await tester.pumpAndSettle();
  await openEditorPage(tester);
}

bool enabled(WidgetTester tester, String key) =>
    tester.widget<TextButton>(find.byKey(ValueKey(key))).onPressed != null;

Future<void> open(WidgetTester tester, int index) async {
  await tapClip(tester, index);
  await tester.pumpAndSettle();
}

/// 開面板、把滑桿拉到 [value] 放手。
Future<void> setSlider(
  WidgetTester tester,
  String button,
  String slider,
  double value,
) async {
  await tester.tap(find.byKey(ValueKey(button)));
  await tester.pumpAndSettle();
  final widget = tester.widget<Slider>(find.byKey(ValueKey(slider)));
  widget.onChanged!(value);
  await tester.pump();
  widget.onChangeEnd!(value);
  await tester.pumpAndSettle();
}

Future<void> closeSheet(WidgetTester tester) async {
  await tester.tapAt(const Offset(5, 5));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('沒打開任何一段：速度、音量鈕不能按', (tester) async {
    await openApp(tester);
    expect(enabled(tester, 'speed'), isFalse);
    expect(enabled(tester, 'volume'), isFalse);
  });

  testWidgets('打開一段改速度：存進時間軸、留在那段、播放器拿到新速度、復原一步回原狀', (tester) async {
    await openApp(tester);
    await open(tester, 1);
    expect(enabled(tester, 'speed'), isTrue);
    await setSlider(tester, 'speed', 'speed-slider', 15); // 1.5 倍
    expect(store.stored![1].speed, 150);
    expect(store.stored![0].speed, 100);
    expect(players.created.last.speed, 1.5);
    // 還在單段畫面
    expect(find.byKey(const ValueKey('back-to-timeline')), findsOneWidget);
    // 同一個畫面上拉兩次也只多一步：放手才算
    await closeSheet(tester);
    expect(enabled(tester, 'undo'), isTrue);
    await tester.tap(find.byKey(const ValueKey('undo')));
    await tester.pumpAndSettle();
    expect(store.stored![1].speed, 100);
    expect(enabled(tester, 'undo'), isFalse);
  });

  testWidgets('改音量：100 以上設放大、以下設音量；留一個復原步驟', (tester) async {
    await openApp(tester);
    await open(tester, 0);
    await setSlider(tester, 'volume', 'volume-slider', 150);
    expect(store.stored![0].volume, 150);
    expect(players.created.last.gain, 1.5);
    // 面板還開著：直接再拉一次
    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('volume-slider')),
    );
    slider.onChanged!(40);
    slider.onChangeEnd!(40);
    await tester.pumpAndSettle();
    expect(store.stored![0].volume, 40);
    expect(players.created.last.gain, 1);
    expect(players.created.last.volume, 0.4);
    await closeSheet(tester);
    await tester.tap(find.byKey(const ValueKey('undo')));
    await tester.pumpAndSettle();
    expect(store.stored![0].volume, 150); // 只退一步
  });

  testWidgets('改完速度再分割：不會說「跟畫面上的不一樣」，兩半都保留速度', (tester) async {
    await openApp(tester);
    await open(tester, 1);
    await setSlider(tester, 'speed', 'speed-slider', 15);
    await closeSheet(tester);
    players.created.last.advanceTo(const Duration(milliseconds: 4000));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('split')));
    await tester.pumpAndSettle();
    expect(store.stored, hasLength(3));
    expect([for (final c in store.stored!) c.speed], [100, 150, 150]);
  });

  testWidgets('原片沒聲音的段：音量鈕不能按，寫「這段沒有聲音」', (tester) async {
    await openApp(tester, audio: false);
    await open(tester, 0);
    expect(enabled(tester, 'volume'), isFalse);
    expect(find.text('這段沒有聲音'), findsOneWidget);
    expect(enabled(tester, 'speed'), isTrue);
  });

  testWidgets('打開一段時用它存的速度和音量播', (tester) async {
    await openApp(
      tester,
      clips: const [
        Clip(file: '/data/a.mp4', start: 0, end: 300, speed: 200, volume: 150),
      ],
    );
    await open(tester, 0);
    final p = players.created.last;
    expect(p.speed, 2);
    expect(p.gain, 1.5);
    expect(p.volume, 1);
  });

  testWidgets('片段列：長度用變速後的、有「2.0x」、音量 0 有靜音記號', (tester) async {
    await openApp(
      tester,
      clips: const [
        Clip(file: '/data/a.mp4', start: 0, end: 300, speed: 200),
        Clip(file: '/data/b.mp4', start: 0, end: 300, volume: 0),
        Clip(file: '/data/c.mp4', start: 0, end: 300),
      ],
    );
    expect(find.text('2.5 秒'), findsOneWidget); // 300 格 ÷ 2
    expect(find.text('2.0x'), findsOneWidget);
    expect(find.byKey(const ValueKey('clip-muted-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('clip-muted-0')), findsNothing);
  });
}
