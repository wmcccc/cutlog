import 'dart:io';

import 'package:app/logic/thumb_index.dart';
import 'package:app/media/thumbnailer.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/import_page.dart';
import 'package:app/ui/preview_controller.dart';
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

class Page {
  Page(this.tester, {FakePlayerFactory? players})
    : players = players ?? FakePlayerFactory();

  final WidgetTester tester;
  final FakePlayerFactory players;
  final store = FakeThumbStore();
  final starter = FakeThumbStarter();

  Future<void> open() async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...trimOverrides(),
          videoPickerProvider.overrideWithValue(
            FakeVideoPicker(() async => pathA),
          ),
          mediaRunnerProvider.overrideWithValue(
            FakeMediaRunner(
              onFfmpeg: (args, control) async => throw StateError('不該'),
              onProbe: (args) => okResult(args, probeJson()),
            ),
          ),
          previewPlayerFactoryProvider.overrideWithValue(players.call),
          thumbStoreProvider.overrideWithValue(store),
          thumbStarterProvider.overrideWithValue(starter.call),
        ],
        child: const MaterialApp(home: ImportPage()),
      ),
    );
    await tester.tap(find.text('從相簿選影片'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
  }

  Finder get slider => find.byType(Slider);
  Slider get sliderWidget => tester.widget<Slider>(slider);
  Finder get thumb => find.byKey(const ValueKey('scrub-thumb'));

  String get thumbPath =>
      (tester.widget<Image>(thumb).image as FileImage).file.path;

  /// 按住拖動軸中間（不放手）。
  Future<TestGesture> press() async {
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await tester.pump(const Duration(milliseconds: 200));
    return gesture;
  }

  Future<void> coarseDone() async {
    starter.single.coarse.complete(thumbSet(ThumbStage.coarse, 4));
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('1. 開好影片有拖動軸，跟著播放位置走', (tester) async {
    final page = Page(tester);
    await page.open();
    expect(page.sliderWidget.value, 0);
    expect(page.sliderWidget.max, 14378000);
    page.players.single.advanceTo(const Duration(seconds: 2));
    await tester.pump();
    expect(page.sliderWidget.value, 2000000);
    expect(page.thumb, findsNothing);
  });

  testWidgets('2. 播放器位置超過總長度：拖動軸停在最右邊，不當掉', (tester) async {
    final page = Page(tester);
    await page.open();
    page.players.single.advanceTo(const Duration(seconds: 20));
    await tester.pump();
    expect(page.sliderWidget.value, page.sliderWidget.max);
  });

  testWidgets('3. 總長度是 0：拖動軸停用', (tester) async {
    final page = Page(
      tester,
      players: FakePlayerFactory(
        (s) => FakePreviewPlayer(s, duration: Duration.zero),
      ),
    );
    await page.open();
    expect(page.sliderWidget.onChanged, isNull);
  });

  testWidgets('4. 按住：顯示該位置的縮圖和秒數；放手：跳過去、縮圖收掉', (tester) async {
    final page = Page(tester);
    await page.open();
    await page.coarseDone();
    final gesture = await page.press();
    // 中間約 7.2 秒 → 第一段第 2 張（4～8 秒）
    expect(page.thumbPath, '/t/coarse/1.jpg');
    expect(find.textContaining('7.189 / 14.378'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('preview-play')))
          .onPressed,
      isNull,
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(page.thumb, findsNothing);
    expect(page.players.single.calls.last, 'seek 7189');
  });

  testWidgets('5. 按住拖到最左邊：換成第一張；換圖時留著舊圖不閃', (tester) async {
    final page = Page(tester);
    await page.open();
    await page.coarseDone();
    final gesture = await page.press();
    // 第一下移動只讓 Flutter 認出「在拖了」，第二下才更新位置
    await gesture.moveBy(const Offset(-50, 0));
    await gesture.moveBy(const Offset(-1000, 0));
    await tester.pump();
    expect(page.thumbPath, '/t/coarse/0.jpg');
    expect(tester.widget<Image>(page.thumb).gaplessPlayback, isTrue);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('6. 縮圖還沒好：顯示「縮圖準備中」，放手照樣跳', (tester) async {
    final page = Page(tester);
    await page.open();
    final gesture = await page.press();
    expect(find.text('縮圖準備中'), findsOneWidget);
    expect(page.thumb, findsNothing);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(page.players.single.calls.last, startsWith('seek '));
    expect(find.text('縮圖準備中'), findsNothing);
  });

  testWidgets('7. 縮圖失敗：拖的時候寫「縮圖失敗」，完整錯誤一直看得到', (tester) async {
    final page = Page(tester);
    await page.open();
    page.starter.single.coarse.completeError(
      const ThumbnailException('FFmpeg 輸出：boom'),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('FFmpeg 輸出：boom'), findsOneWidget);
    await tester.ensureVisible(page.slider);
    await tester.pumpAndSettle();
    final gesture = await page.press();
    expect(find.text('縮圖失敗'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('8. 第二段失敗：照樣用第一段，同時看得到錯誤', (tester) async {
    final page = Page(tester);
    await page.open();
    await page.coarseDone();
    page.starter.single.fine.completeError(const ThumbnailException('第二段壞了'));
    await tester.pumpAndSettle();
    expect(find.textContaining('第二段壞了'), findsOneWidget);
    await tester.ensureVisible(page.slider);
    await tester.pumpAndSettle();
    final gesture = await page.press();
    expect(page.thumbPath, startsWith('/t/coarse/'));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('9. 縮圖檔讀不到：顯示檔名和原因，不是空白', (tester) async {
    final page = Page(tester);
    await page.open();
    await page.coarseDone();
    final gesture = await page.press();
    final image = tester.widget<Image>(page.thumb);
    final shown = image.errorBuilder!(
      tester.element(page.thumb),
      const FileSystemException('No such file'),
      null,
    );
    final text = (shown as Center).child! as Text;
    expect(text.data, contains('/t/coarse/1.jpg'));
    expect(text.data, contains('No such file'));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('10. 只有警告、縮圖還在做：寫「準備中」不是「失敗」，警告看得到', (tester) async {
    final page = Page(tester);
    page.store.warnings = ['刪不掉舊縮圖 /x'];
    await page.open();
    expect(find.text('刪不掉舊縮圖 /x'), findsOneWidget);
    final gesture = await page.press();
    expect(find.text('縮圖準備中'), findsOneWidget);
    expect(find.text('縮圖失敗'), findsNothing);
    await gesture.up();
    await tester.pumpAndSettle();
  });
}
