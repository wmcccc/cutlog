/// 整條預覽和長條時間軸（畫面層）。
library;

import 'package:app/logic/clip.dart';
import 'package:app/logic/thumb_index.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/import_page.dart';
import 'package:app/ui/preview_controller.dart';
import 'package:app/ui/sequence_controller.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_audio_focus.dart';
import 'fake_export.dart';
import 'fake_preview_player.dart';
import 'fake_thumbs.dart';
import 'fake_trim.dart';
import 'fake_video_picker.dart';

// 兩段各 5 秒（300 格 = 300 點寬）
const clips = [
  Clip(file: '/videos/a.mp4', start: 0, end: 300),
  Clip(file: '/videos/b.mp4', start: 0, end: 300),
];

class Page {
  Page(this.tester, {FakePlayerFactory? players, this.missing = const {}})
    : players = players ?? FakePlayerFactory();

  final Set<String> missing;
  final WidgetTester tester;
  final FakePlayerFactory players;
  final focus = FakeAudioFocus();
  final store = FakeTimelineStore();
  final thumbs = FakeThumbStarter();
  final thumbStore = FakeThumbStore();
  late ProviderContainer container;

  Future<void> show([List<Clip> list = clips]) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    store.stored = list;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...trimOverrides(
            store: store,
            sequencePlayers: players,
            focus: focus,
            missing: missing,
          ),
          fakeExport(),
          videoPickerProvider.overrideWithValue(
            FakeVideoPicker(() async => null),
          ),
          mediaRunnerProvider.overrideWithValue(
            FakeMediaRunner(
              onFfmpeg: (a, c) async => throw StateError('不該執行 FFmpeg'),
              onProbe: (args) => okResult(args, probeJson()),
            ),
          ),
          previewPlayerFactoryProvider.overrideWithValue(
            FakePlayerFactory().call,
          ),
          thumbStoreProvider.overrideWithValue(thumbStore),
          thumbStarterProvider.overrideWithValue(thumbs.call),
        ],
        child: const MaterialApp(home: ImportPage()),
      ),
    );
    container = ProviderScope.containerOf(
      tester.element(find.byType(ImportPage)),
    );
    await container.read(timelineControllerProvider.notifier).load();
    await tester.pumpAndSettle();
  }

  SequenceState get state => container.read(sequenceControllerProvider);
  Finder get strip => find.byKey(const ValueKey('clip-strip'));
  Finder get playButton => find.byKey(const ValueKey('sequence-play'));
  Finder get back => find.byKey(const ValueKey('back-to-timeline'));

  double get scrolled => tester
      .state<ScrollableState>(
        find.descendant(of: strip, matching: find.byType(Scrollable)),
      )
      .position
      .pixels;

  FakePreviewPlayer of(String file) =>
      players.created.lastWhere((p) => p.source == file && !p.closed);

  /// 手指按住時間軸往左拖 [distance] 點（不放手）。
  Future<TestGesture> dragStrip(double distance) async {
    final gesture = await tester.startGesture(tester.getCenter(strip));
    // 第一下只讓 Flutter 認出在拖
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();
    await gesture.moveBy(Offset(-distance, 0));
    await tester.pump(const Duration(milliseconds: 300));
    return gesture;
  }

  Future<void> release(TestGesture gesture) async {
    await gesture.up();
    await tester.pumpAndSettle();
  }

  /// 播放中畫面一直在更新，不能用 pumpAndSettle。
  Future<void> tick() async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }
}

void main() {
  testWidgets('打開剪輯頁：整條預覽、播放鈕、總秒數、中間的播放線', (tester) async {
    final page = Page(tester);
    await page.show();
    expect(find.text('0.000 / 10.000 秒'), findsOneWidget);
    expect(page.playButton, findsOneWidget);
    expect(page.back, findsNothing);
    expect(
      tester.getCenter(find.byKey(const ValueKey('playhead'))).dx,
      tester.getCenter(page.strip).dx,
    );
    // 第一段的左邊正好在播放線上
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('clip-cell-0'))).dx,
      400,
    );
  });

  testWidgets('沒有片段：沒有整條預覽', (tester) async {
    final page = Page(tester);
    await page.show(const []);
    expect(page.playButton, findsNothing);
    expect(find.byKey(const ValueKey('playhead')), findsNothing);
  });

  testWidgets('播放：時間軸自己跟著走，按暫停停住', (tester) async {
    final page = Page(tester);
    await page.show();
    await tester.tap(page.playButton);
    await page.tick();
    expect(find.text('暫停'), findsOneWidget);

    page.of('/videos/a.mp4').position = const Duration(seconds: 2);
    await page.tick();
    expect(page.scrolled, 120);
    expect(find.text('2.000 / 10.000 秒'), findsOneWidget);

    await tester.tap(page.playButton);
    await tester.pumpAndSettle();
    expect(find.text('播放'), findsOneWidget);
    expect(page.of('/videos/a.mp4').isPlaying, isFalse);
  });

  testWidgets('拖時間軸：秒數跟著手指，放手後跳過去停住', (tester) async {
    final page = Page(tester);
    await page.show();
    final gesture = await page.dragStrip(400);
    final frame = page.state.scrub!;
    expect(frame, closeTo(page.scrolled, 1));
    expect(frame, greaterThan(300));
    expect(tester.widget<FilledButton>(page.playButton).onPressed, isNull);

    await page.release(gesture);
    expect(page.state.scrub, isNull);
    expect(page.state.frame, frame);
    expect(page.state.playing, isFalse);
    expect(page.of('/videos/b.mp4').position.inMilliseconds, greaterThan(0));
    expect(tester.widget<FilledButton>(page.playButton).onPressed, isNotNull);
  });

  testWidgets('播放中拖：先暫停，播放線不跟手指搶，放手停在那裡', (tester) async {
    final page = Page(tester);
    await page.show();
    await tester.tap(page.playButton);
    await page.tick();
    final gesture = await page.dragStrip(100);
    expect(page.state.playing, isFalse);
    expect(page.state.scrub, greaterThan(50));
    await page.release(gesture);
    expect(page.state.playing, isFalse);
    expect(page.state.frame, greaterThan(50));
  });

  testWidgets('甩一下滑行：滑完才算放手', (tester) async {
    final page = Page(tester);
    await page.show();
    await tester.fling(page.strip, const Offset(-200, 0), 1500);
    await tester.pumpAndSettle();
    expect(page.state.scrub, isNull);
    expect(page.state.frame, closeTo(page.scrolled, 1));
    expect(page.state.frame, greaterThan(200));
  });

  testWidgets('拖過頭：停在開頭或結尾', (tester) async {
    final page = Page(tester);
    await page.show();
    await tester.drag(page.strip, const Offset(500, 0));
    await tester.pumpAndSettle();
    expect(page.state.frame, 0);
    await tester.drag(page.strip, const Offset(-3000, 0));
    await tester.pumpAndSettle();
    expect(page.state.frame, 600);
    expect(find.text('10.000 / 10.000 秒'), findsOneWidget);
  });

  testWidgets('拖的時候用那一段的縮圖蓋住畫面；還沒做好顯示準備中', (tester) async {
    final page = Page(tester);
    await page.show();
    var gesture = await page.dragStrip(50);
    expect(find.text('縮圖準備中'), findsOneWidget);
    await page.release(gesture);

    page.thumbs.jobs[0].coarse.complete(thumbSet(ThumbStage.coarse, 4));
    await tester.pumpAndSettle();
    gesture = await page.dragStrip(50);
    expect(find.byKey(const ValueKey('sequence-thumb')), findsOneWidget);
    await page.release(gesture);
    expect(find.byKey(const ValueKey('sequence-thumb')), findsNothing);
  });

  testWidgets('畫面方向跟第一段：第一段直的，整個框就是直的', (tester) async {
    final page = Page(
      tester,
      players: FakePlayerFactory(
        (source) => FakePreviewPlayer(
          source,
          width: source.endsWith('a.mp4') ? 1080 : 1920,
          height: source.endsWith('a.mp4') ? 1920 : 1080,
        ),
      ),
    );
    await page.show();
    final canvas = find.byKey(const ValueKey('sequence-canvas'));
    final before = tester.getSize(canvas);
    expect(before.width / before.height, closeTo(1080 / 1920, 0.001));

    await tester.drag(page.strip, const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(page.state.player!.index, 1);
    expect(tester.getSize(canvas), before);
    // 橫的那段在直的框裡完整放得下：寬度貼齊、上下黑邊
    final video = tester.getSize(
      find.byKey(const ValueKey('video:/videos/b.mp4')),
    );
    expect(video.width, closeTo(before.width, 0.5));
    expect(video.height, closeTo(before.width * 1080 / 1920, 0.5));
  });

  testWidgets('拖到原檔讀不到的片段：只有黑畫面', (tester) async {
    final page = Page(tester, missing: {'/videos/b.mp4'});
    // 縮圖也會為同一支不見的影片報錯，不用再顯示一次
    page.thumbStore.failWithPath = true;
    await page.show();
    expect(find.textContaining('縮圖壞了 /videos/a.mp4'), findsOneWidget);
    expect(find.textContaining('縮圖壞了 /videos/b.mp4'), findsNothing);
    // 格子上有圖示，頁面上沒有一長串錯誤
    expect(find.byIcon(Icons.image_not_supported), findsOneWidget);
    expect(find.textContaining('原檔不見了'), findsNothing);
    final gesture = await page.dragStrip(400);
    expect(find.byKey(const ValueKey('sequence-broken')), findsOneWidget);
    expect(find.byKey(const ValueKey('sequence-thumb')), findsNothing);
    expect(find.text('縮圖準備中'), findsNothing);
    expect(find.text('縮圖失敗'), findsNothing);
    await page.release(gesture);
  });

  testWidgets('拖到播放器開不起來的片段：只有黑畫面；拖回好的片段照常', (tester) async {
    final page = Page(
      tester,
      players: FakePlayerFactory(
        (source) => FakePreviewPlayer(
          source,
          openError: source == '/videos/b.mp4' ? StateError('不見了') : null,
        ),
      ),
    );
    await page.show();
    final gesture = await page.dragStrip(400);
    expect(find.byKey(const ValueKey('sequence-broken')), findsOneWidget);
    await gesture.moveBy(const Offset(300, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('sequence-broken')), findsNothing);
    await page.release(gesture);
  });

  testWidgets('打不開的片段：畫面上顯示完整錯誤', (tester) async {
    final page = Page(
      tester,
      players: FakePlayerFactory(
        (source) => FakePreviewPlayer(
          source,
          openError: source.endsWith('b.mp4') ? StateError('檔案不見了') : null,
        ),
      ),
    );
    await page.show();
    expect(find.textContaining('檔案不見了'), findsNothing);
    await tester.drag(page.strip, const Offset(-450, 0));
    await tester.pumpAndSettle();
    expect(find.textContaining('檔案不見了'), findsOneWidget);
    expect(find.textContaining('第 2 段'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('點一段：換成單段畫面；按回整條回到原位置', (tester) async {
    final page = Page(tester);
    await page.show();
    await tester.drag(page.strip, const Offset(-150, 0));
    await tester.pumpAndSettle();
    final frame = page.state.frame;

    await tapClip(tester, 0);
    await tester.pumpAndSettle();
    expect(page.playButton, findsNothing);
    expect(find.byKey(const ValueKey('playhead')), findsNothing);
    expect(find.byKey(const ValueKey('preview-play')), findsOneWidget);
    expect(find.textContaining('開頭：'), findsOneWidget);

    await tester.ensureVisible(page.back);
    await tester.tap(page.back);
    await tester.pumpAndSettle();
    expect(find.textContaining('開頭：'), findsNothing);
    expect(page.playButton, findsOneWidget);
    expect(page.state.frame, frame);
    expect(page.scrolled, closeTo(frame.toDouble(), 1));
  });

  testWidgets('單段畫面時拖時間軸只是捲動，不會跳整條', (tester) async {
    final page = Page(tester);
    await page.show();
    await tapClip(tester, 0);
    await tester.pumpAndSettle();
    await tester.drag(page.strip, const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(page.state.scrub, isNull);
    expect(page.state.player, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('切到背景：暫停', (tester) async {
    final page = Page(tester);
    await page.show();
    await tester.tap(page.playButton);
    await page.tick();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(milliseconds: 50));
    expect(page.state.playing, isFalse);
    expect(page.of('/videos/a.mp4').isPlaying, isFalse);
    expect(page.focus.calls.last, 'release');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(page.state.playing, isFalse);
  });
}
