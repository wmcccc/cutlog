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
  testWidgets('沒打開任何一段、播放線在最前面：黑畫面插在最前面', (tester) async {
    await openApp(tester);
    expect(enabled(tester, 'add-black'), isTrue);
    await press(tester, 'add-black');
    expect(kinds(), ['black 0-180', 'video 0-300', 'video 60-600']);
    expect(find.byKey(const ValueKey('clip-solid-0')), findsOneWidget);
    expect(playhead(tester), 0);
  });

  testWidgets('紅線在第 2 段中間加白畫面：切開、插中間、播放線在白畫面開頭', (tester) async {
    await openApp(tester);
    await lineAt(tester, 480); // 第二段的原片第 240 格
    await press(tester, 'add-white');
    expect(kinds(), [
      'video 0-300',
      'video 60-240',
      'white 0-180',
      'video 240-600',
    ]);
    expect(playhead(tester), 300 + 180);
  });

  testWidgets('播放中加黑畫面：先暫停，插在暫停那格', (tester) async {
    await openApp(tester);
    final seq = container(tester).read(sequenceControllerProvider.notifier);
    await seq.toggle();
    await settle(tester);
    expect(container(tester).read(sequenceControllerProvider).playing, isTrue);

    await tester.tap(find.byKey(const ValueKey('add-black')));
    await settle(tester);

    expect(container(tester).read(sequenceControllerProvider).playing, isFalse);
    expect(kinds(), contains('black 0-180'));
    final i = store.stored!.indexWhere((c) => c.type == ClipType.black);
    var start = 0;
    for (final c in store.stored!.take(i)) {
      start += c.end - c.start;
    }
    expect(playhead(tester), start, reason: '播放線在黑畫面開頭，沒有繼續往前走');
  });

  testWidgets('一次復原就全部回來（切開和插入算一步）', (tester) async {
    await openApp(tester);
    await lineAt(tester, 480);
    await press(tester, 'add-black');
    expect(store.stored, hasLength(4));
    await press(tester, 'undo');
    expect(kinds(), ['video 0-300', 'video 60-600']);
    await press(tester, 'redo');
    expect(store.stored, hasLength(4));
  });

  testWidgets('打開黑畫面：速度、音量灰掉並寫原因；可以刪除', (tester) async {
    await openApp(tester);
    await press(tester, 'add-black');
    await open(tester, 0);
    expect(find.text('黑畫面沒有速度和音量'), findsOneWidget);
    expect(enabled(tester, 'speed'), isFalse);
    expect(enabled(tester, 'volume'), isFalse);
    expect(enabled(tester, 'delete'), isTrue);
    await press(tester, 'delete');
    expect(kinds(), ['video 0-300', 'video 60-600']);
  });

  testWidgets('紅線在黑畫面中間分割：兩半都還是黑，長度加起來不變', (tester) async {
    await openApp(tester);
    await press(tester, 'add-black');
    await lineAt(tester, 60);
    await press(tester, 'split');
    expect(kinds().take(2), ['black 0-60', 'black 60-180']);
  });

  testWidgets('加黑再加白（播放線在黑的中間）：黑被切開，白插中間', (tester) async {
    await openApp(tester);
    await press(tester, 'add-black');
    await lineAt(tester, 60);
    await press(tester, 'add-white');
    expect(kinds().take(3), ['black 0-60', 'white 0-180', 'black 60-180']);
  });
}
