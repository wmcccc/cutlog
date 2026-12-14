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
  final c = ProviderScope.containerOf(
    tester.element(find.byKey(const ValueKey('clip-strip'))),
  ).read(sequenceControllerProvider.notifier);
  unawaited(c.startScrub());
  await settle(tester);
  c.scrubTo(frame);
  unawaited(c.endScrub());
  await settle(tester);
}

/// 紅線放到第二段（原片 1 秒起、前面一段 300 格）的原片第 [ms] 毫秒。
Future<void> moveTo(WidgetTester tester, int ms) =>
    lineAt(tester, 300 + ms * 60 ~/ 1000 - 60);

List<String> stored() => [
  for (final c in store.stored!) '${c.file} ${c.start}-${c.end}',
];

int playhead(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byKey(const ValueKey('clip-strip'))),
).read(sequenceControllerProvider).shownFrame;

const noSplit = '離剪點頭尾不到 0.1 秒，不能分割';

void main() {
  testWidgets('紅線在最前面、沒選任何一段：分割、刪除、復原、重做都不能按', (tester) async {
    await openApp(tester);
    for (final key in ['split', 'delete', 'undo', 'redo']) {
      expect(enabled(tester, key), isFalse, reason: key);
    }
    // 紅線在最前面（剪點開頭）：寫出不能分割的原因；沒選段：寫「先點一段」
    expect(find.text(noSplit), findsOneWidget);
    expect(find.text('先點一段'), findsOneWidget);
  });

  testWidgets('紅線在第 2 段中間按分割：兩段、播放線在剪點', (tester) async {
    await openApp(tester);
    // 紅線在剪點開頭：不能分割、寫出原因
    await lineAt(tester, 300);
    expect(enabled(tester, 'split'), isFalse);
    expect(find.text(noSplit), findsOneWidget);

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

  testWidgets('存檔失敗：顯示完整錯誤，片段不變', (tester) async {
    await openApp(tester);
    await open(tester, 1);
    store.saveError = StateError('寫不進去');
    await press(tester, 'delete');
    expect(find.textContaining('寫不進去'), findsOneWidget);
    expect(stored(), hasLength(2));
  });
}
