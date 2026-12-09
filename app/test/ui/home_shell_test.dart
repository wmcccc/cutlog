import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/main.dart';
import 'package:app/media/camera_session.dart';
import 'package:app/media/cover_maker.dart';
import 'package:app/media/exporter.dart' show CleanupReport;
import 'package:app/ui/export_controller.dart';
import 'package:app/ui/home_shell.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/preview_controller.dart';
import 'package:app/ui/recording_controller.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  final covers = FakeCoverMaker();
  final players = FakePlayerFactory();
  final exportController = FakeExportController();

  /// 開 app 時「清相機殘留」被叫了幾次。
  int cleanerCalls = 0;
  Completer<void>? cleanerGate;
  Object? cleanerError;
  CleanupReport cleanerReport = const CleanupReport(deleted: [], failures: []);

  Widget get app => ProviderScope(
    overrides: [
      ...trimOverrides(store: store, keeper: keeper, covers: covers),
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

/// 記下 app 要求的畫面方向（`SystemChrome.setPreferredOrientations`）。
/// 空的清單 = 交回系統（照手機的自動旋轉設定）。
List<List<String>> watchOrientationRequests(WidgetTester tester) {
  final requests = <List<String>>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') {
        requests.add([for (final o in call.arguments as List) o as String]);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return requests;
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump();
  }
}

final recordButton = find.byKey(const ValueKey('record-button'));
final editorButton = find.byKey(const ValueKey('open-editor'));
final backButton = find.byKey(const ValueKey('back-to-camera'));
final importButton = find.text('從相簿匯入');

/// 剪輯頁蓋在拍攝頁上面（拍攝頁留著，相機不用重開），
/// 所以「拍攝頁在不在畫面上」看錄影鈕是不是被擋住：點得到才算在。
bool cameraOnTop(WidgetTester tester) =>
    recordButton.hitTestable().evaluate().isNotEmpty;

bool enabled(WidgetTester tester, Finder button) =>
    tester.widget<IconButton>(button).onPressed != null;

Future<void> openEditor(WidgetTester tester) async {
  await tester.tap(editorButton);
  await tester.pumpAndSettle();
}

Future<void> tapBack(WidgetTester tester) async {
  await tester.tap(backButton);
  await tester.pumpAndSettle();
}

/// 手機的返回鍵／返回手勢。
Future<void> systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('1. 開 app 先看到拍攝頁；有進剪輯頁的按鈕，剪輯頁還沒打開', (tester) async {
    final r = ShellRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    expect(cameraOnTop(tester), isTrue);
    expect(editorButton, findsOneWidget);
    expect(importButton, findsNothing);
  });

  testWidgets('2. 按拍攝頁的按鈕進剪輯頁；按左上角 ← 回拍攝頁', (tester) async {
    final r = ShellRig();
    await tester.pumpWidget(r.app);
    await settle(tester);

    await openEditor(tester);
    expect(importButton, findsOneWidget);
    expect(cameraOnTop(tester), isFalse);

    await tapBack(tester);
    expect(cameraOnTop(tester), isTrue);
    expect(importButton, findsNothing);
  });

  testWidgets('3. 剪輯頁按手機返回鍵也回拍攝頁（不是關掉 app）', (tester) async {
    final r = ShellRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    await openEditor(tester);

    await systemBack(tester);
    expect(cameraOnTop(tester), isTrue);
    expect(importButton, findsNothing);
  });

  testWidgets('3b. 進剪輯頁就跟著手機轉；用 ← 或返回鍵回拍攝頁都轉回固定直向', (tester) async {
    final r = ShellRig();
    final requests = watchOrientationRequests(tester);
    await tester.pumpWidget(r.app);
    await settle(tester);
    expect(requests, isEmpty);

    await openEditor(tester);
    expect(requests, [<String>[]]);
    await tapBack(tester);
    expect(requests.last, ['DeviceOrientation.portraitUp']);

    await openEditor(tester);
    expect(requests.last, isEmpty);
    await systemBack(tester);
    expect(requests, [
      <String>[],
      ['DeviceOrientation.portraitUp'],
      <String>[],
      ['DeviceOrientation.portraitUp'],
    ]);
  });

  testWidgets('3c. 匯出中按返回鍵被擋下：留在剪輯頁，也不轉回直向', (tester) async {
    final r = ShellRig();
    final requests = watchOrientationRequests(tester);
    await tester.pumpWidget(r.app);
    await settle(tester);
    await openEditor(tester);
    r.exportController.show(
      const ExportState(checked: true, phase: ExportPhase.exporting),
    );
    await settle(tester);

    await systemBack(tester);
    expect(cameraOnTop(tester), isFalse);
    expect(requests, [<String>[]]);
  });

  testWidgets('4. 剪輯頁左右滑不會回拍攝頁（之前的錯誤：滑片段列會滑回拍攝頁）', (tester) async {
    final r = ShellRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    await openEditor(tester);

    for (final dx in [500.0, -500.0]) {
      await tester.flingFrom(const Offset(400, 300), Offset(dx, 0), 2000);
      await tester.pumpAndSettle();
      expect(importButton, findsOneWidget, reason: '往 $dx 滑');
      expect(cameraOnTop(tester), isFalse, reason: '往 $dx 滑');
    }
  });

  testWidgets('5. 進剪輯頁再回來，相機不重開', (tester) async {
    final r = ShellRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    await openEditor(tester);
    await tapBack(tester);
    expect(r.camera.calls.where((c) => c == 'open back'), hasLength(1));
    expect(r.camera.calls, isNot(contains('close')));
    expect(find.byKey(const ValueKey('camera:back')), findsOneWidget);
  });

  testWidgets('6. 錄影中進剪輯頁的按鈕停用；存好後恢復', (tester) async {
    final r = ShellRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    expect(enabled(tester, editorButton), isTrue);

    final finger = await tester.startGesture(tester.getCenter(recordButton));
    await settle(tester);
    expect(find.text('錄影中'), findsOneWidget);
    expect(enabled(tester, editorButton), isFalse);

    await tester.tap(editorButton, warnIfMissed: false);
    await settle(tester);
    expect(importButton, findsNothing);

    await finger.up();
    await settle(tester);
    expect(r.store.stored, hasLength(1));
    expect(enabled(tester, editorButton), isTrue);
    await openEditor(tester);
    expect(importButton, findsOneWidget);
  });

  testWidgets('7. 匯出中（含存相簿）← 停用、返回鍵也回不去；結束後恢復', (tester) async {
    final r = ShellRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    await openEditor(tester);

    for (final phase in [ExportPhase.exporting, ExportPhase.saving]) {
      r.exportController.show(ExportState(checked: true, phase: phase));
      await settle(tester);
      expect(enabled(tester, backButton), isFalse, reason: '$phase');
      await systemBack(tester);
      expect(importButton, findsOneWidget, reason: '$phase 返回鍵不能回去');
      expect(cameraOnTop(tester), isFalse, reason: '$phase');
    }

    r.exportController.show(const ExportState(checked: true));
    await settle(tester);
    expect(enabled(tester, backButton), isTrue);
    await systemBack(tester);
    expect(cameraOnTop(tester), isTrue);
  });

  for (final how in ['←', '返回鍵']) {
    testWidgets('8. 剪輯頁正在播放，按 $how 回拍攝頁 → 停播', (tester) async {
      final r = ShellRig();
      await tester.pumpWidget(r.app);
      await settle(tester);
      await openEditor(tester);

      await tester.tap(importButton);
      await tester.pumpAndSettle();
      final play = find.byKey(const ValueKey('preview-play'));
      await tester.ensureVisible(play);
      await tester.tap(play);
      await tester.pump();
      expect(r.players.last.isPlaying, isTrue);

      how == '←' ? await tapBack(tester) : await systemBack(tester);
      expect(cameraOnTop(tester), isTrue);
      expect(r.players.last.isPlaying, isFalse);
    });
  }

  group('進剪輯頁按鈕的樣子', () {
    Finder cover() => find.descendant(
      of: editorButton,
      matching: find.byKey(const ValueKey('editor-cover')),
    );

    testWidgets('9. 時間軸沒有片段：顯示圖示，沒有封面', (tester) async {
      final r = ShellRig();
      await tester.pumpWidget(r.app);
      await settle(tester);
      expect(cover(), findsNothing);
      expect(
        find.descendant(of: editorButton, matching: find.byType(Icon)),
        findsOneWidget,
      );
    });

    testWidgets('10. 有片段：顯示「最後一段」的封面；錄好新的一段就換成新的', (tester) async {
      final r = ShellRig();
      const first = Clip(file: '/videos/rec_0.mp4', start: 12, end: 289);
      r.store.stored = [first];
      await tester.pumpWidget(r.app);
      await settle(tester);
      await tester.pumpAndSettle();
      Image image() => tester.widget<Image>(cover());
      expect(
        (image().image as FileImage).file.path,
        '/covers/${CoverMaker.nameFor(first)}',
      );

      final finger = await tester.startGesture(tester.getCenter(recordButton));
      await tester.pump(const Duration(seconds: 1));
      await finger.up();
      await settle(tester);
      await tester.pumpAndSettle();
      expect(r.store.stored, hasLength(2));
      expect(
        (image().image as FileImage).file.path,
        '/covers/${CoverMaker.nameFor(r.store.stored!.last)}',
      );
    });

    testWidgets('11. 最後一段封面還沒做好或做失敗：顯示圖示（不顯示別段的封面）', (tester) async {
      final r = ShellRig();
      const last = Clip(file: '/videos/rec_1.mp4', start: 0, end: 289);
      r.store.stored = const [
        Clip(file: '/videos/rec_0.mp4', start: 0, end: 289),
        last,
      ];
      r.covers.errors[CoverMaker.nameFor(last)] = StateError('壞檔');
      await tester.pumpWidget(r.app);
      await settle(tester);
      await tester.pumpAndSettle();
      expect(cover(), findsNothing);
      expect(
        find.descendant(of: editorButton, matching: find.byType(Icon)),
        findsOneWidget,
      );
    });

    testWidgets('12. 相機打不開（例：沒權限）也能進剪輯頁', (tester) async {
      final r = ShellRig();
      r.camera.errors['open back'] = StateError('沒有相機權限');
      await tester.pumpWidget(r.app);
      await settle(tester);
      expect(find.byKey(const ValueKey('retry-camera')), findsOneWidget);
      expect(enabled(tester, editorButton), isTrue);
      await openEditor(tester);
      expect(importButton, findsOneWidget);
    });
  });

  group('開 app 清相機殘留（要在相機打開之前）', () {
    testWidgets('13. 清完才開相機；之前拍攝頁顯示準備中', (tester) async {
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

    testWidgets('14. 清不掉的檔案：顯示完整原因，相機照樣開', (tester) async {
      final r = ShellRig()
        ..cleanerReport = const CleanupReport(
          deleted: [],
          failures: ['刪不掉相機留下的半成品 /cache/REC1.mp4：沒有權限'],
        );
      await tester.pumpWidget(r.app);
      await settle(tester);
      expect(r.camera.calls, contains('open back'));

      await openEditor(tester);
      expect(find.textContaining('刪不掉相機留下的半成品'), findsOneWidget);
      expect(find.textContaining('/cache/REC1.mp4'), findsOneWidget);
    });

    testWidgets('15. 清殘留本身丟例外：顯示完整原因，相機照樣開', (tester) async {
      final r = ShellRig()..cleanerError = StateError('找不到快取資料夾');
      await tester.pumpWidget(r.app);
      await settle(tester);
      expect(r.camera.calls, contains('open back'));
      await openEditor(tester);
      expect(find.textContaining('找不到快取資料夾'), findsOneWidget);
    });

    testWidgets('16. 沒有殘留：不顯示任何提示', (tester) async {
      final r = ShellRig();
      await tester.pumpWidget(r.app);
      await settle(tester);
      await openEditor(tester);
      expect(find.textContaining('半成品'), findsNothing);
    });
  });
}
