import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/ui/import_page.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/sequence_controller.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';
import '../media/fake_media_runner.dart';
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
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (args, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => okResult(args, probeJson(audio: audio)),
          ),
        ),
        thumbStoreProvider.overrideWithValue(FakeThumbStore()),
        thumbStarterProvider.overrideWithValue(FakeThumbStarter().call),
        ...trimOverrides(
          store: store,
          content: FakeContentVideos(),
          sequencePlayers: players,
        ),
        fakeExport(),
      ],
      child: const MaterialApp(home: ImportPage()),
    ),
  );
  await ProviderScope.containerOf(tester.element(find.byType(ImportPage)))
      .read(timelineControllerProvider.notifier)
      .load();
  await tester.pumpAndSettle();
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

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

ProviderContainer containerOf(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byKey(const ValueKey('clip-strip'))),
);

int? selectedIndex(WidgetTester tester) =>
    switch (containerOf(tester).read(importControllerProvider)) {
      ImportLoaded(:final index) => index,
      _ => null,
    };

/// 把紅線放到整條的第 [frame] 格（跟手指拖時間軸一樣的流程）。
Future<void> lineAt(WidgetTester tester, int frame) async {
  final c = containerOf(tester).read(sequenceControllerProvider.notifier);
  unawaited(c.startScrub());
  await settle(tester);
  c.scrubTo(frame);
  unawaited(c.endScrub());
  await settle(tester);
}

Future<void> closeSheet(WidgetTester tester) async {
  await tester.tapAt(const Offset(5, 5));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('沒選任何一段：速度、音量鈕不能按，寫「先點一段」', (tester) async {
    await openApp(tester);
    expect(enabled(tester, 'speed'), isFalse);
    expect(enabled(tester, 'volume'), isFalse);
    expect(find.text('先點一段'), findsOneWidget);
  });

  testWidgets('打開一段改速度：存進時間軸、留在那段、播放器拿到新速度、復原一步回原狀', (tester) async {
    await openApp(tester);
    await open(tester, 1);
    expect(enabled(tester, 'speed'), isTrue);
    await setSlider(tester, 'speed', 'speed-slider', 15); // 1.5 倍
    expect(store.stored![1].speed, 150);
    expect(store.stored![0].speed, 100);
    // 選取還在（預覽用的速度和音量由整條播放器管，見 sequence_player_test）
    expect(selectedIndex(tester), 1);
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
    // 面板還開著：直接再拉一次
    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('volume-slider')),
    );
    slider.onChanged!(40);
    slider.onChangeEnd!(40);
    await tester.pumpAndSettle();
    expect(store.stored![0].volume, 40);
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
    await lineAt(tester, 300 + 180); // 1.5 倍的第二段，開頭後 180 格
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
