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

const a = Clip(file: '/data/a.mp4', start: 0, end: 300);
const b = Clip(file: '/data/b.mp4', start: 60, end: 600);

late FakeTimelineStore store;
late FakePlayerFactory players;

Future<void> openApp(WidgetTester tester) async {
  store = FakeTimelineStore()..stored = [a, b];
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
            onProbe: (args) => okResult(args, probeJson()),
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

Future<void> press(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

Future<void> open(WidgetTester tester, int index) async {
  await tapClip(tester, index);
  await tester.pumpAndSettle();
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// 把紅線放到整條的第 [frame] 格（跟手指拖時間軸一樣的流程）。
Future<void> lineAt(WidgetTester tester, int frame) async {
  final c = container(tester).read(sequenceControllerProvider.notifier);
  unawaited(c.startScrub());
  await settle(tester);
  c.scrubTo(frame);
  unawaited(c.endScrub());
  await settle(tester);
}

/// 紅線放到第二段（從原片 1 秒起、前面一段 300 格）的原片第 [ms] 毫秒。
Future<void> moveTo(WidgetTester tester, int ms) =>
    lineAt(tester, 300 + ms * 60 ~/ 1000 - 60);

List<String> kinds() => [
  for (final c in store.stored!) '${c.type.name} ${c.start}-${c.end}',
];

int playhead(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byKey(const ValueKey('clip-strip'))),
).read(sequenceControllerProvider).shownFrame;

ProviderContainer container(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byKey(const ValueKey('clip-strip'))),
);

void main() {
  testWidgets('紅線在第 2 段中間按定格：前半、定格、後半，播放線停在定格開頭', (tester) async {
    await openApp(tester);
    await moveTo(tester, 4000); // 第 240 格
    expect(enabled(tester, 'freeze'), isTrue);
    await press(tester, 'freeze');
    expect(kinds(), [
      'video 0-300',
      'video 60-240',
      'freeze 0-180',
      'video 240-600',
    ]);
    expect(store.stored![2].freezeAt, 240);
    expect(store.stored![2].file, '/data/b.mp4');
    expect(playhead(tester), 300 + 180);
  });

  testWidgets('紅線在剪點開頭按定格：定格排在這段前面，停的還是那一格', (tester) async {
    await openApp(tester);
    await lineAt(tester, 300);
    await press(tester, 'freeze');
    expect(kinds(), ['video 0-300', 'freeze 0-180', 'video 60-600']);
    expect(store.stored![1].freezeAt, 60);
    expect(playhead(tester), 300);
  });

  testWidgets('復原一次：定格和切開一起回來', (tester) async {
    await openApp(tester);
    await moveTo(tester, 4000);
    await press(tester, 'freeze');
    await press(tester, 'undo');
    expect(kinds(), ['video 0-300', 'video 60-600']);
  });

  testWidgets('紅線在靜止段上：定格鈕不能按，寫原因', (tester) async {
    await openApp(tester);
    expect(enabled(tester, 'freeze'), isTrue);
    await press(tester, 'add-black');
    expect(enabled(tester, 'freeze'), isFalse);
    expect(find.text('黑畫面不能做定格'), findsOneWidget);
  });

  testWidgets('選定格：速度、音量、定格都不能按', (tester) async {
    await openApp(tester);
    await moveTo(tester, 4000);
    await press(tester, 'freeze');
    await open(tester, 2);
    expect(enabled(tester, 'speed'), isFalse);
    expect(enabled(tester, 'volume'), isFalse);
    expect(enabled(tester, 'freeze'), isFalse);
    expect(find.text('定格沒有速度和音量'), findsOneWidget);
  });
}
