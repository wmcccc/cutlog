import 'package:app/logic/clip.dart';
import 'package:app/main.dart';
import 'package:app/ui/export_controller.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/preview_controller.dart';
import 'package:app/ui/sequence_controller.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:flutter/gestures.dart';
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

const a = Clip(file: '/data/a.mp4', start: 0, end: 120);
const b = Clip(file: '/data/b.mp4', start: 0, end: 120);
const c = Clip(file: '/data/c.mp4', start: 0, end: 120);

late FakeTimelineStore store;
late FakePlayerFactory players;
late FakeExportController export;
late ProviderContainer container;

Future<void> openApp(WidgetTester tester, {List<Clip>? clips}) async {
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  store = FakeTimelineStore()..stored = clips ?? [a, b, c];
  export = FakeExportController();
  players = FakePlayerFactory(
    (s) => FakePreviewPlayer(s, duration: const Duration(milliseconds: 2000)),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (args, x) async => throw StateError('不該執行 FFmpeg'),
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
        fakeExport(export),
        ...cameraOverrides(),
      ],
      child: const MainApp(),
    ),
  );
  await tester.pumpAndSettle();
  await openEditorPage(tester);
  container = ProviderScope.containerOf(
    tester.element(find.byKey(const ValueKey('clip-strip'))),
  );
}

List<String> stored() => [for (final x in store.stored!) x.file];

Offset cellCenter(WidgetTester tester, int i) =>
    tester.getCenter(find.byKey(ValueKey('clip-cell-$i')));

/// 長按第 [i] 段，回傳還按著的手指。
Future<TestGesture> hold(WidgetTester tester, int i) async {
  final g = await tester.startGesture(cellCenter(tester, i));
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
  return g;
}

Future<void> dragTo(WidgetTester tester, TestGesture g, double dx) async {
  // 分兩次移動（tests.md）
  await g.moveBy(Offset(dx / 2, 0));
  await tester.pump();
  await g.moveBy(Offset(dx / 2, 0));
  await tester.pump();
}

double tileWidth(WidgetTester tester, int i) =>
    tester.getSize(find.byKey(ValueKey('reorder-tile-$i'))).width;

void main() {
  testWidgets('長按第 3 段拖到最前面放開：順序變了、播放線在第 1 段開頭', (tester) async {
    await openApp(tester);
    final g = await hold(tester, 2);
    await dragTo(tester, g, -400);
    await g.up();
    await tester.pumpAndSettle();
    expect(stored(), ['/data/c.mp4', '/data/a.mp4', '/data/b.mp4']);
    expect(container.read(sequenceControllerProvider).shownFrame, 0);
    expect(find.byKey(const ValueKey('reorder-tile-0')), findsNothing);
  });

  testWidgets('拖到後面：播放線在被拖那段的新開頭', (tester) async {
    await openApp(tester);
    final g = await hold(tester, 0);
    await dragTo(tester, g, 400);
    await g.up();
    await tester.pumpAndSettle();
    expect(stored(), ['/data/b.mp4', '/data/c.mp4', '/data/a.mp4']);
    expect(container.read(sequenceControllerProvider).shownFrame, 240);
  });

  testWidgets('換順序時每個方塊一樣寬，放手後恢復原寬', (tester) async {
    await openApp(tester);
    final before = tester.getSize(find.byKey(const ValueKey('clip-cell-0')));
    final g = await hold(tester, 1);
    await dragTo(tester, g, 10);
    expect({for (var i = 0; i < 3; i++) tileWidth(tester, i)}, hasLength(1));
    await g.up();
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const ValueKey('clip-cell-0'))), before);
  });

  testWidgets('放回原位：順序不變、沒有復原步驟', (tester) async {
    await openApp(tester);
    final g = await hold(tester, 1);
    await dragTo(tester, g, 4);
    await g.up();
    await tester.pumpAndSettle();
    expect(stored(), ['/data/a.mp4', '/data/b.mp4', '/data/c.mp4']);
    expect(store.saved, isEmpty);
  });

  testWidgets('拖到一半手勢被取消：順序不變、離開換順序模式', (tester) async {
    await openApp(tester);
    final g = await hold(tester, 2);
    await dragTo(tester, g, -400);
    await g.cancel();
    await tester.pumpAndSettle();
    expect(stored(), ['/data/a.mp4', '/data/b.mp4', '/data/c.mp4']);
    expect(find.byKey(const ValueKey('reorder-tile-0')), findsNothing);
    expect(store.saved, isEmpty);
  });

  testWidgets('點一下仍是打開；一般左右拖不會進換順序', (tester) async {
    await openApp(tester);
    await tapClip(tester, 1);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('back-to-timeline')), findsOneWidget);

    final g = await tester.startGesture(cellCenter(tester, 0));
    await g.moveBy(const Offset(-30, 0));
    await tester.pump();
    await g.moveBy(const Offset(-30, 0));
    await tester.pump(kLongPressTimeout + const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('reorder-tile-0')), findsNothing);
    await g.up();
    await tester.pumpAndSettle();
    expect(store.saved, isEmpty);
  });

  testWidgets('匯出中長按沒反應', (tester) async {
    await openApp(tester);
    export.show(const ExportState(checked: true, phase: ExportPhase.exporting));
    await tester.pump();
    final g = await hold(tester, 1);
    expect(find.byKey(const ValueKey('reorder-tile-0')), findsNothing);
    await g.up();
    await tester.pumpAndSettle();
    expect(store.saved, isEmpty);
  });

  testWidgets('整條播放中長按：先暫停', (tester) async {
    await openApp(tester);
    final seq = container.read(sequenceControllerProvider.notifier);
    await seq.toggle();
    await tester.pump();
    expect(container.read(sequenceControllerProvider).playing, isTrue);
    final g = await hold(tester, 1);
    await tester.pump();
    expect(container.read(sequenceControllerProvider).playing, isFalse);
    await g.up();
    await tester.pumpAndSettle();
  });

  testWidgets('存檔失敗：順序不變、顯示完整錯誤', (tester) async {
    await openApp(tester);
    store.saveError = StateError('寫不進去');
    final g = await hold(tester, 2);
    await dragTo(tester, g, -400);
    await g.up();
    await tester.pumpAndSettle();
    expect(stored(), ['/data/a.mp4', '/data/b.mp4', '/data/c.mp4']);
    expect(find.textContaining('寫不進去'), findsOneWidget);
  });

  testWidgets('20 段：拖到右邊緣會自動捲動，能放到最後面', (tester) async {
    final many = [
      for (var i = 0; i < 20; i++)
        Clip(file: '/data/$i.mp4', start: 0, end: 120),
    ];
    await openApp(tester, clips: many);
    final g = await hold(tester, 0);
    await dragTo(tester, g, 500); // 手指到 1040，靠右緣
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(stored().last, '/data/0.mp4');
    expect(stored().first, '/data/1.mp4');
  });

  testWidgets('打開了一段（單段畫面，沒有播放線）再長按：方塊列要看得到', (tester) async {
    final long = [
      a,
      b,
      const Clip(file: '/data/long.mp4', start: 0, end: 2600),
    ];
    await openApp(tester, clips: long);
    await tapClip(tester, 2);
    await tester.pumpAndSettle();
    final strip = tester.getRect(find.byKey(const ValueKey('clip-strip')));
    final g = await tester.startGesture(Offset(540, strip.center.dy));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    await tester.pump();
    // 方塊列要真的畫在螢幕上（曾因 Stack 縮成 0 寬而整條空白）
    final tile = tester.getRect(find.byKey(const ValueKey('reorder-tile-0')));
    expect(tile.overlaps(const Rect.fromLTWH(0, 0, 1080, 1920)), isTrue);
    expect(find.byKey(const ValueKey('reorder-drag')), findsOneWidget);
    await g.up();
    await tester.pumpAndSettle();
  });
}
