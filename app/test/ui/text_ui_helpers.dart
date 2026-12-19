/// 文字畫面測試共用：開剪輯頁、放紅線、讀預覽畫了什麼。
library;

import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timestamp.dart';
import 'package:app/media/text_fonts.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/import_page.dart';
import 'package:app/ui/sequence_controller.dart';
import 'package:app/ui/text_edit_controller.dart';
import 'package:app/ui/text_overlay.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';
import '../media/fake_media_runner.dart';
import 'fake_export.dart';
import 'fake_preview_player.dart';
import 'fake_thumbs.dart';
import 'fake_trim.dart';

/// A 5 秒、B 9 秒，共 840 格。
const clipA = Clip(file: '/data/a.mp4', start: 0, end: 300);
const clipB = Clip(file: '/data/b.mp4', start: 60, end: 600);

late FakeTimelineStore store;
late FakeTemplateStore templateStore;
late FakeFontStore fontStore;
late FakeContentVideos fontContent;

Future<void> openEditor(
  WidgetTester tester, {
  List<Clip> clips = const [clipA, clipB],
  List<TextItem> texts = const [],
  Size screen = const Size(800, 1600),
  Size videoSize = const Size(1920, 1080),
  FakeTemplateStore? templates,
  FakeFontStore? fonts,
  FakeContentVideos? content,
  FakeCaptureReader? captureTimes,
  TimestampSettings stamp = const TimestampSettings(),
}) async {
  templateStore = templates ?? FakeTemplateStore();
  fontStore = fonts ?? FakeFontStore();
  fontContent = content ?? FakeContentVideos();
  // 畫面測試在假時鐘裡，真的載入字型會卡住；載入改成立刻成功
  final realLoad = loadedFonts.loadFunction;
  loadedFonts.loadFunction = (family, bytes) async {};
  addTearDown(() => loadedFonts.loadFunction = realLoad);
  store = FakeTimelineStore()
    ..stored = clips
    ..storedTexts = texts
    ..storedTimestamp = stamp;
  final players = FakePlayerFactory(
    (s) => FakePreviewPlayer(
      s,
      duration: const Duration(milliseconds: 14400),
      width: videoSize.width,
      height: videoSize.height,
    ),
  );
  tester.view.physicalSize = screen;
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
          templates: templateStore,
          fonts: fontStore,
          captureTimes: captureTimes,
          content: fontContent,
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

ProviderContainer containerOf(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ImportPage)));

TextEditState textState(WidgetTester tester) =>
    containerOf(tester).read(textEditControllerProvider);

TimelineState timelineState(WidgetTester tester) =>
    containerOf(tester).read(timelineControllerProvider);

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// 把紅線放到整條的第 [frame] 格（跟手指拖時間軸一樣的流程）。
Future<void> lineAt(WidgetTester tester, int frame) async {
  final c = containerOf(tester).read(sequenceControllerProvider.notifier);
  unawaited(c.startScrub());
  await settle(tester);
  c.scrubTo(frame);
  unawaited(c.endScrub());
  await settle(tester);
}

int playhead(WidgetTester tester) =>
    containerOf(tester).read(sequenceControllerProvider).shownFrame;

/// 預覽現在畫的文字（照畫的順序，後面的蓋在前面）。
List<String> overlayTexts(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.byKey(const ValueKey('text-overlay')),
  );
  return [for (final i in (paint.painter! as TextOverlayPainter).items) i.text];
}

/// 預覽現在畫的樣式（同 [overlayTexts] 的順序）。
List<TextLook> overlayLooks(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.byKey(const ValueKey('text-overlay')),
  );
  return [for (final i in (paint.painter! as TextOverlayPainter).items) i.look];
}

Rect canvasRect(WidgetTester tester) =>
    tester.getRect(find.byKey(const ValueKey('sequence-canvas')));

/// 第 [look] 的文字框中心在螢幕上的位置。
Offset centerOf(WidgetTester tester, TextLook look) {
  final r = canvasRect(tester);
  return Offset(r.left + look.x * r.width, r.top + look.y * r.height);
}

/// 兩段拖動（第一下只讓 Flutter 認出在拖，見 `.claude/rules/tests.md`）。
Future<void> dragBy(WidgetTester tester, Offset from, Offset delta) async {
  final gesture = await tester.startGesture(from);
  await gesture.moveBy(Offset(delta.dx.sign * 10, delta.dy.sign * 10));
  await tester.pump();
  await gesture.moveBy(delta - Offset(delta.dx.sign * 10, delta.dy.sign * 10));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

Future<void> press(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

bool enabled(WidgetTester tester, String key) =>
    tester.widget<ButtonStyleButton>(find.byKey(ValueKey(key))).onPressed !=
    null;
