import 'dart:async';

import 'package:app/main.dart';
import 'package:app/media/camera_session.dart';
import 'package:app/media/exporter.dart' show CleanupReport;
import 'package:app/ui/export_controller.dart';
import 'package:app/ui/home_shell.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/preview_controller.dart';
import 'package:app/ui/recording_controller.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_camera_device.dart';
import '../media/fake_media_runner.dart';
import 'fake_export.dart';
import 'fake_preview_player.dart';
import 'fake_thumbs.dart';
import 'fake_trim.dart';
import 'fake_video_picker.dart';

class ShellRig {
  ShellRig() {
    keeper.rename = (_) => '/videos/rec_1.mp4';
  }

  final camera = FakeCameraDevice();
  final store = FakeTimelineStore();
  final keeper = FakeVideoKeeper();
  final players = FakePlayerFactory();
  final exportController = FakeExportController();

  /// 開 app 時「清相機殘留」被叫了幾次。
  int cleanerCalls = 0;
  Completer<void>? cleanerGate;
  Object? cleanerError;
  CleanupReport cleanerReport = const CleanupReport(deleted: [], failures: []);

  Widget get app => ProviderScope(
    overrides: [
      ...trimOverrides(store: store, keeper: keeper),
      fakeExport(exportController),
      videoPickerProvider.overrideWithValue(
        FakeVideoPicker(() async => '/data/a.mp4'),
      ),
      mediaRunnerProvider.overrideWithValue(
        FakeMediaRunner(
          onFfmpeg: (args, control) async => throw StateError('不該執行 FFmpeg'),
          onProbe: (args) => okResult(args, probeJson(duration: '3.000000')),
        ),
      ),
      previewPlayerFactoryProvider.overrideWithValue(players.call),
      thumbStoreProvider.overrideWithValue(FakeThumbStore()),
      thumbStarterProvider.overrideWithValue(FakeThumbStarter().call),
      cameraSessionProvider.overrideWithValue(CameraSession(camera)),
      cameraLeftoverCleanerProvider.overrideWithValue(() async {
        cleanerCalls++;
        await cleanerGate?.future;
        if (cleanerError case final e?) throw e;
        return cleanerReport;
      }),
    ],
    child: const MainApp(),
  );
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump();
  }
}

final recordButton = find.byKey(const ValueKey('record-button'));
final importButton = find.text('從相簿選影片');

/// 拍攝頁滑開後還留在畫面樹裡（為了保住相機），所以用位置判斷在不在螢幕上。
bool onScreen(WidgetTester tester, Finder finder) {
  if (finder.evaluate().isEmpty) return false;
  final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
  final x = tester.getCenter(finder).dx;
  return x >= 0 && x <= width;
}

/// 手指從左往右滑（進剪輯頁）；負數是從右往左滑（回拍攝頁）。
Future<void> swipe(WidgetTester tester, double dx) async {
  await tester.fling(find.byType(PageView), Offset(dx, 0), 2000);
  await tester.pump(const Duration(seconds: 1));
  await settle(tester);
}

void main() {
  testWidgets('1. 開 app 先看到拍攝頁；剪輯頁在左邊', (tester) async {
    final r = ShellRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    expect(recordButton, findsOneWidget);
    expect(importButton, findsNothing);
  });

  testWidgets('2. 從左往右滑進剪輯頁，反方向滑回拍攝頁', (tester) async {
    final r = ShellRig();
    await tester.pumpWidget(r.app);
    await settle(tester);

    await swipe(tester, 500);
    expect(importButton, findsOneWidget);
    expect(onScreen(tester, recordButton), isFalse);

    await swipe(tester, -500);
    expect(onScreen(tester, recordButton), isTrue);
    expect(importButton, findsNothing);
  });

  testWidgets('3. 離開拍攝頁後相機不被丟掉：回來還是開著', (tester) async {
    final r = ShellRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    await swipe(tester, 500);
    await swipe(tester, -500);
    expect(r.camera.calls.where((c) => c == 'open back'), hasLength(1));
    expect(find.byKey(const ValueKey('camera:back')), findsOneWidget);
  });

  testWidgets('4. 錄影中滑不走（連手指在錄影鈕上斜著滑也不會切頁）；放開後才能滑', (tester) async {
    final r = ShellRig();
    await tester.pumpWidget(r.app);
    await settle(tester);

    final finger = await tester.startGesture(tester.getCenter(recordButton));
    await settle(tester);
    await finger.moveBy(const Offset(300, 0));
    await tester.pump(const Duration(seconds: 1));
    expect(recordButton, findsOneWidget);
    expect(find.text('錄影中'), findsOneWidget);

    await swipe(tester, 500); // 另一根手指在別處滑
    expect(importButton, findsNothing);
    expect(find.text('錄影中'), findsOneWidget);

    await finger.up();
    await settle(tester);
    expect(r.store.stored, hasLength(1));

    await swipe(tester, 500);
    expect(importButton, findsOneWidget);
  });

  testWidgets('5. 匯出中（含存相簿）不能滑到拍攝頁；結束後恢復', (tester) async {
    final r = ShellRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    await swipe(tester, 500);
    expect(importButton, findsOneWidget);

    for (final phase in [ExportPhase.exporting, ExportPhase.saving]) {
      r.exportController.show(ExportState(checked: true, phase: phase));
      await settle(tester);
      await swipe(tester, -500);
      expect(importButton, findsOneWidget, reason: '$phase 不能滑');
      expect(onScreen(tester, recordButton), isFalse, reason: '$phase 不能滑');
    }

    r.exportController.show(const ExportState(checked: true));
    await settle(tester);
    await swipe(tester, -500);
    expect(onScreen(tester, recordButton), isTrue);
  });

  testWidgets('6. 剪輯頁正在播放，滑到拍攝頁 → 停播', (tester) async {
    final r = ShellRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    await swipe(tester, 500);
    await tester.pumpAndSettle(); // 等滑動完全停下來，捲動中不接收點擊

    await tester.tap(importButton);
    await tester.pumpAndSettle();
    final play = find.byKey(const ValueKey('preview-play'));
    await tester.ensureVisible(play);
    await tester.tap(play);
    await tester.pump();
    expect(r.players.last.isPlaying, isTrue);

    await swipe(tester, -500);
    expect(onScreen(tester, recordButton), isTrue);
    expect(r.players.last.isPlaying, isFalse);
  });

  group('開 app 清相機殘留（要在相機打開之前）', () {
    testWidgets('7. 清完才開相機；之前拍攝頁顯示準備中', (tester) async {
      final r = ShellRig()..cleanerGate = Completer<void>();
      await tester.pumpWidget(r.app);
      await settle(tester);
      expect(r.cleanerCalls, 1);
      expect(r.camera.calls, isEmpty, reason: '還在清，不能開相機');
      expect(recordButton, findsNothing);
      expect(find.text('準備相機中…'), findsOneWidget);

      r.cleanerGate!.complete();
      await settle(tester);
      expect(r.camera.calls, contains('open back'));
      expect(recordButton, findsOneWidget);
      expect(r.cleanerCalls, 1);
    });

    testWidgets('8. 清不掉的檔案：顯示完整原因，相機照樣開', (tester) async {
      final r = ShellRig()
        ..cleanerReport = const CleanupReport(
          deleted: [],
          failures: ['刪不掉相機留下的半成品 /cache/REC1.mp4：沒有權限'],
        );
      await tester.pumpWidget(r.app);
      await settle(tester);
      expect(r.camera.calls, contains('open back'));

      await swipe(tester, 500);
      expect(find.textContaining('刪不掉相機留下的半成品'), findsOneWidget);
      expect(find.textContaining('/cache/REC1.mp4'), findsOneWidget);
    });

    testWidgets('9. 清殘留本身丟例外：顯示完整原因，相機照樣開', (tester) async {
      final r = ShellRig()..cleanerError = StateError('找不到快取資料夾');
      await tester.pumpWidget(r.app);
      await settle(tester);
      expect(r.camera.calls, contains('open back'));
      await swipe(tester, 500);
      expect(find.textContaining('找不到快取資料夾'), findsOneWidget);
    });

    testWidgets('10. 沒有殘留：不顯示任何提示', (tester) async {
      final r = ShellRig();
      await tester.pumpWidget(r.app);
      await settle(tester);
      await swipe(tester, 500);
      expect(find.textContaining('半成品'), findsNothing);
    });
  });
}
