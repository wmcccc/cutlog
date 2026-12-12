import 'dart:async';

import 'package:app/ui/edit_bar.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/import_page.dart';
import 'package:app/ui/preview_controller.dart';
import 'package:app/ui/preview_view.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_preview_player.dart';
import 'fake_thumbs.dart';
import 'fake_video_picker.dart';
import 'fake_trim.dart';

const pathA = '/data/a.mp4';
const pathB = '/data/b.mp4';

class Page {
  Page(this.tester, {FakePlayerFactory? players, this.json})
    : players = players ?? FakePlayerFactory();

  final WidgetTester tester;
  final FakePlayerFactory players;
  String? json;
  String? next = pathA;
  bool probeFails = false;

  Future<void> show() => tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...trimOverrides(),
        videoPickerProvider.overrideWithValue(
          FakeVideoPicker(() async => next),
        ),
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (args, control) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => probeFails
                ? failedResult(args, output: 'probe boom')
                : okResult(args, json ?? probeJson()),
          ),
        ),
        previewPlayerFactoryProvider.overrideWithValue(players.call),
        thumbStoreProvider.overrideWithValue(FakeThumbStore()),
        thumbStarterProvider.overrideWithValue(FakeThumbStarter().call),
      ],
      child: const MaterialApp(home: ImportPage()),
    ),
  );

  Future<void> pick([String? path = pathA]) async {
    next = path;
    await tester.tap(find.text('從相簿匯入'));
    await tester.pumpAndSettle();
  }

  Finder get playButton => find.byKey(const ValueKey('preview-play'));

  String get playLabel =>
      (tester.widget<FilledButton>(playButton).child! as Text).data!;

  bool get playEnabled =>
      tester.widget<FilledButton>(playButton).onPressed != null;

  /// 先捲到播放按鈕再按（測試畫面只有 800×600，可能要捲動）。
  Future<void> tapPlay() async {
    await tester.ensureVisible(playButton);
    await tester.tap(playButton);
    await tester.pump();
  }

  /// 單段預覽裡的畫面（整條預覽也會顯示同一支影片，不算）。
  Finder videoOf(String path) => find.descendant(
    of: find.byType(PreviewView),
    matching: find.byKey(ValueKey('video:$path')),
  );
}

void main() {
  testWidgets('單段直拍：手機大小的畫面，滑桿不用捲動就看得到（不被擠到編輯鈕後面）', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final page = Page(
      tester,
      players: FakePlayerFactory(
        (s) => FakePreviewPlayer(s, width: 1080, height: 1920),
      ),
    );
    await page.show();
    await page.pick();
    final slider = tester.getRect(find.byType(Slider));
    final editBarTop = tester.getRect(find.byType(EditBar)).top;
    expect(slider.top, greaterThan(0));
    expect(slider.bottom, lessThanOrEqualTo(editBarTop));
  });

  testWidgets('1. 還沒選影片：沒有播放區、沒有播放按鈕', (tester) async {
    final page = Page(tester);
    await page.show();
    expect(page.playButton, findsNothing);
    expect(find.byType(AspectRatio), findsNothing);
  });

  testWidgets('2. 開啟中：顯示「載入預覽中」，播放按鈕停用', (tester) async {
    final gate = Completer<void>();
    final page = Page(
      tester,
      players: FakePlayerFactory((s) => FakePreviewPlayer(s, openGate: gate)),
    );
    await page.show();
    await page.pick();
    expect(find.textContaining('載入預覽中'), findsOneWidget);
    expect(page.playEnabled, isFalse);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('載入預覽中'), findsNothing);
    expect(page.playEnabled, isTrue);
  });

  testWidgets('3. 橫拍準備好：有畫面、比例 16:9、按鈕「播放」、秒數 0.000 / 14.378', (tester) async {
    final page = Page(tester);
    await page.show();
    await page.pick();
    expect(page.videoOf(pathA), findsOneWidget);
    expect(
      tester.widget<AspectRatio>(find.byType(AspectRatio)).aspectRatio,
      closeTo(16 / 9, 1e-9),
    );
    expect(page.playLabel, '播放');
    expect(find.text('0.000 / 14.378 秒'), findsOneWidget);
  });

  testWidgets('4. 按播放 → 按鈕變「暫停」；再按 → 變回「播放」', (tester) async {
    final page = Page(tester);
    await page.show();
    await page.pick();
    await page.tapPlay();
    expect(page.playLabel, '暫停');
    expect(page.players.last.calls, contains('play'));
    await page.tapPlay();
    expect(page.playLabel, '播放');
  });

  testWidgets('5. 位置更新 → 秒數跟著變', (tester) async {
    final page = Page(tester);
    await page.show();
    await page.pick();
    page.players.last.advanceTo(const Duration(milliseconds: 3250));
    await tester.pump();
    expect(find.text('3.250 / 14.378 秒'), findsOneWidget);
  });

  testWidgets('6. 播完 → 按鈕「重播」；按下從頭播', (tester) async {
    final page = Page(tester);
    await page.show();
    await page.pick();
    final player = page.players.last;
    player.advanceTo(player.duration, playing: false);
    await tester.pump();
    expect(page.playLabel, '重播');
    await page.tapPlay();
    expect(player.calls, containsAllInOrder(['seek 0', 'play']));
    expect(page.playLabel, '暫停');
  });

  testWidgets('7. 直拍 1080×1920：比例 9:16，高度不超過畫面 60%，不爆版', (tester) async {
    final page = Page(
      tester,
      players: FakePlayerFactory(
        (s) => FakePreviewPlayer(s, width: 1080, height: 1920),
      ),
    );
    await page.show();
    await page.pick();
    expect(tester.takeException(), isNull);
    final ratio = find.byType(AspectRatio);
    expect(
      tester.widget<AspectRatio>(ratio).aspectRatio,
      closeTo(9 / 16, 1e-9),
    );
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(
      tester.getSize(ratio).height,
      lessThanOrEqualTo(screen.height * 0.6),
    );
    expect(tester.getSize(ratio).width, greaterThan(0));
  });

  testWidgets('8. 正方形 1:1 也正常', (tester) async {
    final page = Page(
      tester,
      players: FakePlayerFactory(
        (s) => FakePreviewPlayer(s, width: 720, height: 720),
      ),
    );
    await page.show();
    await page.pick();
    expect(tester.widget<AspectRatio>(find.byType(AspectRatio)).aspectRatio, 1);
  });

  testWidgets('9. 開不了：顯示可選取的完整錯誤，沒有畫面、沒有播放按鈕', (tester) async {
    final page = Page(
      tester,
      players: FakePlayerFactory(
        (s) => FakePreviewPlayer(s, openError: Exception('Source error 42')),
      ),
    );
    await page.show();
    await page.pick();
    final text = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(text.data, allOf(contains('Source error 42'), contains(pathA)));
    expect(page.videoOf(pathA), findsNothing);
    expect(page.playButton, findsNothing);
  });

  testWidgets('10. 錯誤很長：可以捲動，不爆版', (tester) async {
    final long = List.generate(300, (i) => 'line $i').join('\n');
    final page = Page(
      tester,
      players: FakePlayerFactory(
        (s) => FakePreviewPlayer(s, openError: Exception(long)),
      ),
    );
    await page.show();
    await page.pick();
    expect(tester.takeException(), isNull);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      contains('line 299'),
    );
  });

  testWidgets('11. 沒有聲音的影片：顯示「這支影片沒有聲音」', (tester) async {
    final page = Page(tester, json: probeJson(audio: false));
    await page.show();
    await page.pick();
    expect(find.text('這支影片沒有聲音'), findsOneWidget);
  });

  testWidgets('12. 有聲音的影片：不顯示「沒有聲音」', (tester) async {
    final page = Page(tester);
    await page.show();
    await page.pick();
    expect(find.text('這支影片沒有聲音'), findsNothing);
  });

  testWidgets('13. 播放中切到背景 → 暫停；回到前景 → 保持暫停', (tester) async {
    final page = Page(tester);
    await page.show();
    await page.pick();
    await page.tapPlay();
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(page.players.last.isPlaying, isFalse);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(page.players.last.isPlaying, isFalse);
    expect(page.playLabel, '播放');
  });

  testWidgets('14. 選了 B → 畫面換成 B，A 的畫面不見', (tester) async {
    final page = Page(tester);
    await page.show();
    await page.pick(pathA);
    await page.pick(pathB);
    expect(page.videoOf(pathB), findsOneWidget);
    expect(page.videoOf(pathA), findsNothing);
  });

  testWidgets('15. 有 A 之後選 B 失敗 → 只顯示匯入錯誤，沒有 A 的畫面', (tester) async {
    final page = Page(tester);
    await page.show();
    await page.pick(pathA);
    page.probeFails = true;
    await page.pick(pathB);
    expect(page.videoOf(pathA), findsNothing);
    expect(page.playButton, findsNothing);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      contains('probe boom'),
    );
  });

  testWidgets('換段時舊播放器一關，畫面就不能再用它（No active player）', (tester) async {
    final page = Page(tester);
    await page.show();
    await page.pick(pathA);
    final old = page.players.last;
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ImportPage)),
    );
    var stillShown = false;
    old.onClose = () {
      final state = container.read(previewControllerProvider);
      // 等這一輪跑完再看：狀態可以在同一輪裡接著換掉
      scheduleMicrotask(() {
        final now = container.read(previewControllerProvider);
        stillShown =
            state is PreviewReady &&
            now is PreviewReady &&
            identical(now.player, old);
      });
    };
    await page.pick(pathB);
    expect(old.closed, isTrue);
    expect(stillShown, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('16. 播放中途出錯 → 畫面換成錯誤', (tester) async {
    final page = Page(tester);
    await page.show();
    await page.pick();
    page.players.last.fail('MediaCodec 掛了');
    await tester.pump();
    expect(page.videoOf(pathA), findsNothing);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      contains('MediaCodec 掛了'),
    );
  });

  testWidgets('17. 離開畫面 → 播放器被關掉', (tester) async {
    final page = Page(tester);
    await page.show();
    await page.pick();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(page.players.last.closed, isTrue);
  });
}
