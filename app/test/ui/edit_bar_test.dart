import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/main.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/preview_controller.dart';
import 'package:app/ui/sequence_controller.dart';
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

const a = Clip(file: '/data/a.mp4', start: 0, end: 300);
const b = Clip(file: '/data/b.mp4', start: 60, end: 600);

late FakeTimelineStore store;
late FakePlayerFactory players;

Future<void> openApp(WidgetTester tester) async {
  store = FakeTimelineStore()..stored = [a, b];
  players = FakePlayerFactory(
    (s) => FakePreviewPlayer(s, duration: const Duration(milliseconds: 14400)),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (args, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => okResult(args, probeJson()),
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

Future<void> press(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

Future<void> open(WidgetTester tester, int index) async {
  await tapClip(tester, index);
  await tester.pumpAndSettle();
}

Future<void> moveTo(WidgetTester tester, int ms) async {
  players.created.last.advanceTo(Duration(milliseconds: ms));
  await tester.pumpAndSettle();
}

List<String> stored() => [
  for (final c in store.stored!) '${c.file} ${c.start}-${c.end}',
];

int playhead(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byKey(const ValueKey('clip-strip'))),
).read(sequenceControllerProvider).shownFrame;

const noSplit = '離剪點頭尾不到 0.1 秒，不能分割';

void main() {
  testWidgets('沒打開任何一段：分割、刪除、復原、重做都不能按', (tester) async {
    await openApp(tester);
    for (final key in ['split', 'delete', 'undo', 'redo']) {
      expect(enabled(tester, key), isFalse, reason: key);
    }
    expect(find.text(noSplit), findsNothing);
  });

  testWidgets('打開第 2 段停在中間按分割：兩段、回整條、播放線在剪點', (tester) async {
    await openApp(tester);
    await open(tester, 1);
    // 停在剪點開頭：不能分割、寫出原因
    expect(enabled(tester, 'split'), isFalse);
    expect(find.text(noSplit), findsOneWidget);
    expect(enabled(tester, 'delete'), isTrue);

    await moveTo(tester, 4000); // 第 240 格
    await press(tester, 'split');
    expect(stored(), [
      '/data/a.mp4 0-300',
      '/data/b.mp4 60-240',
      '/data/b.mp4 240-600',
    ]);
    expect(find.byKey(const ValueKey('back-to-timeline')), findsNothing);
    expect(playhead(tester), 300 + 180);
    expect(enabled(tester, 'undo'), isTrue);
  });

  testWidgets('刪除不跳確認、播放線停在原本位置；復原、重做回整條', (tester) async {
    await openApp(tester);
    await open(tester, 1);
    await press(tester, 'delete');
    expect(find.byType(AlertDialog), findsNothing);
    expect(stored(), ['/data/a.mp4 0-300']);
    expect(playhead(tester), 300);

    await open(tester, 0);
    await press(tester, 'undo');
    expect(stored(), hasLength(2));
    expect(find.byKey(const ValueKey('back-to-timeline')), findsNothing);

    await press(tester, 'redo');
    expect(stored(), hasLength(1));
  });

  testWidgets('離結尾不到 0.1 秒也不能分割', (tester) async {
    await openApp(tester);
    await open(tester, 1);
    await moveTo(tester, 9950); // 第 597 格，結尾 600
    expect(enabled(tester, 'split'), isFalse);
    expect(find.text(noSplit), findsOneWidget);
    await moveTo(tester, 9900); // 第 594 格：剛好 0.1 秒
    expect(enabled(tester, 'split'), isTrue);
  });

  testWidgets('打不開的段也能刪', (tester) async {
    await openApp(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byKey(const ValueKey('clip-strip'))),
    );
    container.read(importControllerProvider.notifier).reset();
    // 直接放一個「第 2 段打不開」的狀態
    container.read(importControllerProvider.notifier).state =
        const ImportFailed('打不開', index: 1);
    await tester.pumpAndSettle();
    await press(tester, 'delete');
    expect(stored(), ['/data/a.mp4 0-300']);
  });

  testWidgets('連按刪除兩下：只刪一段', (tester) async {
    await openApp(tester);
    await open(tester, 0);
    final gate = store.saveGate = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('delete')));
    await tester.pump();
    expect(enabled(tester, 'delete'), isFalse);
    gate.complete();
    await tester.pumpAndSettle();
    expect(stored(), ['/data/b.mp4 60-600']);
  });

  testWidgets('剛按設為開頭、還沒存好就分割：兩個都留下', (tester) async {
    await openApp(tester);
    await open(tester, 1);
    await moveTo(tester, 2000); // 第 120 格
    final gate = store.saveGate = Completer<void>();
    final setStart = find.widgetWithText(FilledButton, '設為開頭');
    await tester.ensureVisible(setStart);
    await tester.tap(setStart);
    await tester.pump();
    expect(store.saved, isEmpty, reason: '還卡在存檔');
    await moveTo(tester, 4000);
    await tester.tap(find.byKey(const ValueKey('split')));
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(stored(), [
      '/data/a.mp4 0-300',
      '/data/b.mp4 120-240',
      '/data/b.mp4 240-600',
    ]);
  });

  testWidgets('存檔失敗：顯示完整錯誤，片段不變', (tester) async {
    await openApp(tester);
    await open(tester, 1);
    store.saveError = StateError('寫不進去');
    await press(tester, 'delete');
    expect(find.textContaining('寫不進去'), findsOneWidget);
    expect(stored(), hasLength(2));
  });
}
