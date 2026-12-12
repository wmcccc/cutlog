import 'dart:async';

import 'package:app/media/media_runner.dart';
import 'package:app/media/video_picker.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/import_page.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_thumbs.dart';
import 'fake_video_picker.dart';
import 'slow_probe_runner.dart';
import 'fake_trim.dart';

const pathA = '/data/a.mp4';
const buttonLabel = '從相簿匯入';

FakeMediaRunner probeRunner(MediaResult Function(List<String>) respond) =>
    FakeMediaRunner(
      onFfmpeg: (args, control) async => throw StateError('不該執行 FFmpeg'),
      onProbe: respond,
    );

Future<void> showPage(
  WidgetTester tester,
  VideoPicker picker,
  MediaRunner runner,
) => tester.pumpWidget(
  ProviderScope(
    overrides: [
      ...trimOverrides(),
      videoPickerProvider.overrideWithValue(picker),
      mediaRunnerProvider.overrideWithValue(runner),
      // 電腦上不能真的播影片，一律用假播放器
      thumbStoreProvider.overrideWithValue(FakeThumbStore()),
      thumbStarterProvider.overrideWithValue(FakeThumbStarter().call),
    ],
    child: const MaterialApp(home: ImportPage()),
  ),
);

Finder get button => find.widgetWithText(FilledButton, buttonLabel);

Future<void> tapPick(WidgetTester tester) async {
  await tester.tap(button);
  await tester.pumpAndSettle();
}

/// 匯入後選取的那一段（畫面上不再顯示解析度、長度、檔案，資料看狀態）。
ImportLoaded picked(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ImportPage)))
            .read(importControllerProvider)
        as ImportLoaded;

String sizeText(WidgetTester tester) {
  final info = picked(tester).info!;
  return '${info.displayWidth} × ${info.displayHeight}';
}

/// 畫面上可以選取複製的錯誤文字；沒有就是 null。
String? errorText(WidgetTester tester) {
  final found = find.byType(SelectableText);
  if (found.evaluate().isEmpty) return null;
  return tester.widget<SelectableText>(found).data;
}

void main() {
  testWidgets('1. 一開始看得到按鈕，沒有錯誤、沒有影片資訊', (tester) async {
    await showPage(
      tester,
      FakeVideoPicker(() async => pathA),
      probeRunner((args) => okResult(args, probeJson())),
    );

    expect(button, findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    expect(errorText(tester), isNull);
    expect(find.textContaining('解析度'), findsNothing);
  });

  testWidgets('2. 讀取中顯示「讀取中」，按鈕停用', (tester) async {
    final picked = Completer<String?>();
    await showPage(
      tester,
      FakeVideoPicker(() => picked.future),
      probeRunner((args) => okResult(args, probeJson())),
    );

    await tester.tap(button);
    await tester.pump();

    expect(find.textContaining('讀取中'), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);

    picked.complete(pathA);
    await tester.pumpAndSettle();
    expect(find.textContaining('讀取中'), findsNothing);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
  });

  testWidgets('3. 橫拍：顯示 1920 × 1080、14.400 秒、檔案路徑', (tester) async {
    await showPage(
      tester,
      FakeVideoPicker(() async => pathA),
      probeRunner((args) => okResult(args, probeJson())),
    );

    await tapPick(tester);

    expect(sizeText(tester), '1920 × 1080');
    expect(picked(tester).info!.videoSeconds.toStringAsFixed(3), '14.400');
    expect(picked(tester).path, pathA);
  });

  testWidgets('4. 直拍（檔案 1920×1080、旋轉 -90°）：顯示轉正後的 1080 × 1920', (tester) async {
    await showPage(
      tester,
      FakeVideoPicker(() async => pathA),
      probeRunner(
        (args) => okResult(
          args,
          probeJson(duration: '10.200000', displayMatrixRotation: -90),
        ),
      ),
    );

    await tapPick(tester);

    expect(sizeText(tester), '1080 × 1920');
    expect(picked(tester).info!.videoSeconds.toStringAsFixed(3), '10.200');
  });

  testWidgets('5. 失敗：顯示完整錯誤，而且能選取複製', (tester) async {
    await showPage(
      tester,
      FakeVideoPicker(() async => pathA),
      probeRunner(
        (args) => failedResult(args, output: 'line1 probe-boom\nline2 tail'),
      ),
    );

    await tapPick(tester);

    final text = errorText(tester);
    expect(text, isNotNull);
    expect(text, contains(pathA));
    expect(text, contains('line1 probe-boom\nline2 tail'));
    expect(find.textContaining('解析度'), findsNothing);
  });

  testWidgets('6. 失敗後再選成功：錯誤消失，顯示新影片', (tester) async {
    var broken = true;
    await showPage(
      tester,
      FakeVideoPicker(() async => pathA),
      probeRunner(
        (args) => broken
            ? failedResult(args, output: 'probe-boom')
            : okResult(args, probeJson()),
      ),
    );
    await tapPick(tester);
    expect(errorText(tester), isNotNull);

    broken = false;
    await tapPick(tester);

    expect(errorText(tester), isNull);
    expect(sizeText(tester), '1920 × 1080');
  });

  testWidgets('7. 錯誤訊息很長時可以捲動，不會超出畫面', (tester) async {
    final longOutput = List.generate(300, (i) => 'line $i').join('\n');
    await showPage(
      tester,
      FakeVideoPicker(() async => pathA),
      probeRunner((args) => failedResult(args, output: longOutput)),
    );

    await tapPick(tester);

    expect(tester.takeException(), isNull);
    expect(errorText(tester), contains('line 299'));
    expect(find.byType(Scrollable), findsWidgets);
  });

  testWidgets('8. 按取消：畫面不變，沒錯誤、沒資訊、按鈕能按', (tester) async {
    await showPage(
      tester,
      FakeVideoPicker(() async => null),
      probeRunner((args) => okResult(args, probeJson())),
    );

    await tapPick(tester);

    expect(errorText(tester), isNull);
    expect(find.textContaining('解析度'), findsNothing);
    expect(find.textContaining('讀取中'), findsNothing);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
  });

  testWidgets('9. 等 ffprobe 時也顯示「讀取中」，按鈕停用', (tester) async {
    final probed = Completer<void>();
    final release = Completer<void>();
    await showPage(
      tester,
      FakeVideoPicker(() async => pathA),
      SlowProbeRunner(probed, release),
    );

    await tester.tap(button);
    await tester.pump();
    expect(probed.isCompleted, isTrue);

    expect(find.textContaining('讀取中'), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);

    release.complete();
    await tester.pumpAndSettle();
    expect(sizeText(tester), '1920 × 1080');
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
  });

  testWidgets('10. 很長的檔案路徑不會超出畫面', (tester) async {
    final longPath =
        '/storage/emulated/0/${List.filled(40, '很長的資料夾名稱').join('/')}/a.mp4';
    await showPage(
      tester,
      FakeVideoPicker(() async => longPath),
      probeRunner((args) => okResult(args, probeJson())),
    );

    await tapPick(tester);

    expect(tester.takeException(), isNull);
    expect(picked(tester).path, longPath);
  });

  testWidgets('11. 長片 145 秒：顯示 145.000 秒', (tester) async {
    await showPage(
      tester,
      FakeVideoPicker(() async => pathA),
      probeRunner((args) => okResult(args, probeJson(duration: '145.000000'))),
    );

    await tapPick(tester);

    expect(picked(tester).info!.videoSeconds.toStringAsFixed(3), '145.000');
  });
}
