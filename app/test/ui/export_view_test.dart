import 'package:app/main.dart';
import 'package:app/ui/export_controller.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/preview_controller.dart';
import 'package:app/ui/sequence_controller.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_camera_app.dart';
import 'fake_export.dart';
import 'fake_preview_player.dart';
import 'fake_thumbs.dart';
import 'fake_trim.dart';
import 'fake_video_picker.dart';

const output = '/app/cutlog/cutlog_20261208_090000.mp4';

late FakeExportController export;

Future<void> openApp(
  WidgetTester tester, {
  ExportState initial = const ExportState(checked: true),
}) async {
  export = FakeExportController(initial);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        videoPickerProvider.overrideWithValue(
          FakeVideoPicker(() async => '/data/a.mp4'),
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
        thumbStoreProvider.overrideWithValue(FakeThumbStore()),
        thumbStarterProvider.overrideWithValue(FakeThumbStarter().call),
        fakeExport(export),
        ...trimOverrides(),
        ...cameraOverrides(),
      ],
      child: const MainApp(),
    ),
  );
  await tester.pumpAndSettle();
  await openEditorPage(tester);
}

Finder button(String label) => find.widgetWithText(FilledButton, label);

bool enabled(WidgetTester tester, String label) =>
    tester.widget<FilledButton>(button(label)).onPressed != null;

Future<void> tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(button(label));
  await tester.tap(button(label));
  await tester.pump();
}

Future<void> pick(WidgetTester tester) async {
  await tap(tester, '從相簿匯入');
  await tester.pumpAndSettle();
}

/// 匯入後會停在那一段；按「回整條」才有匯出鈕。
Future<void> pickThenTimeline(WidgetTester tester) async {
  await pick(tester);
  final back = find.byKey(const ValueKey('back-to-timeline'));
  await tester.ensureVisible(back);
  await tester.tap(back);
  await tester.pumpAndSettle();
}

ProviderContainer containerOf(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

Future<void> show(WidgetTester tester, ExportState state) async {
  export.show(state);
  await tester.pump();
}

void main() {
  testWidgets('開 app 就做開 app 檢查，只做一次', (tester) async {
    await openApp(tester);
    await tester.pump();
    expect(export.calls, ['check']);
  });

  testWidgets('還沒選影片 → 匯出按鈕停用', (tester) async {
    await openApp(tester);
    expect(enabled(tester, '匯出'), isFalse);
  });

  testWidgets('檢查還沒做完 → 顯示檢查中，匯出停用', (tester) async {
    await openApp(tester, initial: const ExportState());
    await pickThenTimeline(tester);
    expect(find.textContaining('檢查中'), findsOneWidget);
    expect(enabled(tester, '匯出'), isFalse);
  });

  testWidgets('整條畫面有片段 → 可以按匯出', (tester) async {
    await openApp(tester);
    await pickThenTimeline(tester);
    await tap(tester, '匯出');
    expect(export.calls, ['check', 'export']);
    expect(find.text('取消匯出'), findsNothing);
  });

  testWidgets('打開某一段 → 沒有匯出鈕', (tester) async {
    await openApp(tester);
    await pick(tester);
    expect(button('匯出'), findsNothing);
  });

  testWidgets('拖整條時間軸中 → 匯出停用', (tester) async {
    await openApp(tester);
    await pickThenTimeline(tester);
    final sequence = containerOf(tester)
        .read(sequenceControllerProvider.notifier);
    await sequence.startScrub();
    await tester.pump();
    expect(enabled(tester, '匯出'), isFalse);
  });

  testWidgets('匯出中 → 匯出、播放、選影片都停用，有取消按鈕', (tester) async {
    await openApp(tester);
    await pickThenTimeline(tester);

    await show(
      tester,
      const ExportState(checked: true, phase: ExportPhase.exporting),
    );

    expect(find.textContaining('匯出中'), findsOneWidget);
    expect(enabled(tester, '匯出'), isFalse);
    expect(enabled(tester, '從相簿匯入'), isFalse);
    expect(enabled(tester, '播放'), isFalse);
    await tap(tester, '取消匯出');
    expect(export.calls.last, 'cancel');
  });

  testWidgets('取消中 → 取消按鈕停用', (tester) async {
    await openApp(tester);
    await show(
      tester,
      const ExportState(
        checked: true,
        phase: ExportPhase.exporting,
        cancelling: true,
      ),
    );
    expect(enabled(tester, '取消中…'), isFalse);
  });

  testWidgets('打開某一段時在忙 → 設剪點停用', (tester) async {
    await openApp(tester);
    await pick(tester);
    await show(
      tester,
      const ExportState(checked: true, phase: ExportPhase.exporting),
    );
    expect(enabled(tester, '設為開頭'), isFalse);
    expect(enabled(tester, '設為結尾'), isFalse);
  });

  testWidgets('存相簿中 → 沒有取消按鈕，其他仍停用', (tester) async {
    await openApp(tester);
    await pickThenTimeline(tester);
    await show(
      tester,
      const ExportState(checked: true, phase: ExportPhase.saving),
    );
    expect(find.textContaining('存進相簿中'), findsOneWidget);
    expect(find.text('取消匯出'), findsNothing);
    expect(enabled(tester, '匯出'), isFalse);
    expect(enabled(tester, '從相簿匯入'), isFalse);
  });

  testWidgets('做完 → 按鈕恢復；訊息和完整錯誤可以選取複製', (tester) async {
    await openApp(tester);
    await pickThenTimeline(tester);
    await show(
      tester,
      const ExportState(
        checked: true,
        message: '已存進相簿 ok',
        problems: ['硬體失敗原因 全文', '另一個警告'],
      ),
    );

    for (final text in ['已存進相簿 ok', '硬體失敗原因 全文', '另一個警告']) {
      expect(find.widgetWithText(SelectableText, text), findsOneWidget);
    }
    expect(enabled(tester, '匯出'), isTrue);
    expect(enabled(tester, '從相簿匯入'), isTrue);
  });

  testWidgets('還沒存的影片：沒選影片也列出來，一支一個按鈕', (tester) async {
    await openApp(
      tester,
      initial: const ExportState(
        checked: true,
        unsaved: ['/app/cutlog/old.mp4', output],
        retry: output,
      ),
    );

    expect(find.textContaining('還沒存進相簿'), findsOneWidget);
    expect(find.textContaining('old.mp4'), findsOneWidget);
    await tap(tester, '存進相簿');
    expect(export.calls.last, 'save /app/cutlog/old.mp4');
    await tap(tester, '再存一次');
    expect(export.calls.last, 'save $output');
  });

  testWidgets('忙的時候清單上的按鈕停用', (tester) async {
    // 匯出中不能換頁，所以先在可以換的狀態進剪輯頁，再變成忙碌
    await openApp(
      tester,
      initial: const ExportState(checked: true, unsaved: [output]),
    );
    export.show(
      const ExportState(
        checked: true,
        phase: ExportPhase.saving,
        unsaved: [output],
      ),
    );
    await tester.pump();
    expect(enabled(tester, '存進相簿'), isFalse);
  });
}
