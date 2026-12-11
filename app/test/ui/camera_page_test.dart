import 'package:app/media/camera_device.dart';
import 'package:app/media/camera_session.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:app/ui/camera_page.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/recording_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_camera_device.dart';
import '../media/fake_media_runner.dart';
import '../media/fake_phone_orientation.dart';
import 'fake_trim.dart';

class PageRig {
  PageRig({this.duration = '3.000000'}) {
    keeper.rename = (_) => '/videos/rec_1.mp4';
  }

  final camera = FakeCameraDevice();
  final store = FakeTimelineStore();
  final keeper = FakeVideoKeeper();
  final String duration;

  Widget get app => ProviderScope(
    overrides: [
      ...trimOverrides(store: store, keeper: keeper, orientation: orientation),
      mediaRunnerProvider.overrideWithValue(
        FakeMediaRunner(
          onFfmpeg: (args, control) async => throw StateError('不該執行 FFmpeg'),
          onProbe: (args) => okResult(args, probeJson(duration: duration)),
        ),
      ),
      cameraSessionProvider.overrideWithValue(CameraSession(camera)),
    ],
    child: const MaterialApp(home: Scaffold(body: CameraPage())),
  );

  final orientation = FakePhoneOrientation();
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump();
  }
}

final recordButton = find.byKey(const ValueKey('record-button'));
final switchButton = find.byKey(const ValueKey('switch-camera'));

void main() {
  testWidgets('81/87. 時間軸整理中或存檔壞掉：拍攝頁說明為什麼現在不能錄', (tester) async {
    final r = PageRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(CameraPage)),
    );
    expect(find.textContaining('不能錄影'), findsNothing);

    r.store.loadError = const TimelineFormatException('壞');
    await container.read(timelineControllerProvider.notifier).load();
    await settle(tester);
    expect(find.textContaining('不能錄影'), findsOneWidget);

    r.store.loadError = null;
    await container.read(timelineControllerProvider.notifier).load();
    await settle(tester);
    expect(find.textContaining('不能錄影'), findsNothing);
  });

  testWidgets('1. 進來就開後鏡頭，看到相機畫面和錄影鈕；沒在錄時不顯示秒數', (tester) async {
    final r = PageRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    expect(find.byKey(const ValueKey('camera:back')), findsOneWidget);
    expect(recordButton, findsOneWidget);
    expect(find.textContaining('/ 1:00'), findsNothing);
    expect(find.text('錄影中'), findsNothing);
  });

  testWidgets('2. 按住錄、顯示錄影中和已錄秒數；放開就存進時間軸', (tester) async {
    final r = PageRig();
    await tester.pumpWidget(r.app);
    await settle(tester);

    final finger = await tester.startGesture(tester.getCenter(recordButton));
    await settle(tester);
    expect(find.text('錄影中'), findsOneWidget);
    expect(find.text('0:00 / 1:00'), findsOneWidget);
    await tester.pump(const Duration(seconds: 12));
    expect(find.text('0:12 / 1:00'), findsOneWidget);

    await finger.up();
    await settle(tester);
    expect(find.text('錄影中'), findsNothing);
    expect(r.store.stored, hasLength(1));
  });

  double buttonScale(WidgetTester tester) => tester
      .widget<AnimatedScale>(find.byKey(const ValueKey('record-shrink')))
      .scale;

  testWidgets('14. 手指一碰錄影鈕馬上縮小，滑出去也維持，放開恢復', (tester) async {
    final r = PageRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    expect(buttonScale(tester), 1);

    final finger = await tester.startGesture(tester.getCenter(recordButton));
    await tester.pump();
    expect(buttonScale(tester), lessThan(1));
    await finger.moveBy(const Offset(200, -150));
    await settle(tester);
    expect(buttonScale(tester), lessThan(1));

    await finger.up();
    await settle(tester);
    expect(buttonScale(tester), 1);
  });

  testWidgets('15. 相機打不開時按錄影鈕不縮小', (tester) async {
    final r = PageRig();
    r.camera.errors['open back'] = Exception('打不開');
    await tester.pumpWidget(r.app);
    await settle(tester);

    final finger = await tester.startGesture(tester.getCenter(recordButton));
    await tester.pump();
    expect(buttonScale(tester), 1);
    await finger.up();
  });

  testWidgets('3. 手指滑出錄影鈕還繼續錄；往上滑放大，倍數顯示出來', (tester) async {
    final r = PageRig();
    await tester.pumpWidget(r.app);
    await settle(tester);

    final finger = await tester.startGesture(tester.getCenter(recordButton));
    await settle(tester);
    // 往右 + 往上滑出按鈕很遠
    await finger.moveBy(const Offset(200, -150));
    await settle(tester);
    expect(find.text('錄影中'), findsOneWidget);
    expect(find.text('4.5×'), findsOneWidget);
    expect(r.camera.handles.last.zoom, 4.5);

    await finger.up();
    await settle(tester);
    expect(r.camera.handles.last.zoom, 1.0);
    expect(find.text('4.5×'), findsNothing);
  });

  testWidgets('4. 手指被系統取消（例：拉下通知列）→ 停止並存下', (tester) async {
    final r = PageRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    final finger = await tester.startGesture(tester.getCenter(recordButton));
    await settle(tester);
    await finger.cancel();
    await settle(tester);
    expect(find.text('錄影中'), findsNothing);
    expect(r.store.stored, hasLength(1));
  });

  testWidgets('5. 切換鈕：換成前鏡頭；錄影中停用', (tester) async {
    final r = PageRig();
    await tester.pumpWidget(r.app);
    await settle(tester);

    await tester.tap(switchButton);
    await settle(tester);
    expect(find.byKey(const ValueKey('camera:front')), findsOneWidget);
    expect(find.byKey(const ValueKey('camera:back')), findsNothing);

    final finger = await tester.startGesture(tester.getCenter(recordButton));
    await settle(tester);
    expect(tester.widget<IconButton>(switchButton).onPressed, isNull);
    await finger.up();
    await settle(tester);
    expect(tester.widget<IconButton>(switchButton).onPressed, isNotNull);
  });

  testWidgets('6. 只有一個鏡頭 → 切換鈕停用', (tester) async {
    final r = PageRig();
    r.camera.available = {CameraLens.back};
    await tester.pumpWidget(r.app);
    await settle(tester);
    expect(tester.widget<IconButton>(switchButton).onPressed, isNull);
  });

  testWidgets('7. 太短 → 提示「按住才會錄影」', (tester) async {
    final r = PageRig(duration: '0.050000');
    await tester.pumpWidget(r.app);
    await settle(tester);
    final finger = await tester.startGesture(tester.getCenter(recordButton));
    await settle(tester);
    await finger.up();
    await settle(tester);
    expect(find.textContaining('按住才會錄影'), findsOneWidget);
    expect(r.store.stored, isNull);
  });

  testWidgets('8. 相機打不開 → 顯示完整錯誤（可選取）和重試鈕；錄影鈕按了沒反應', (tester) async {
    final r = PageRig();
    r.camera.errors['open back'] = Exception('CameraAccessDenied 沒有相機權限');
    await tester.pumpWidget(r.app);
    await settle(tester);

    expect(find.byType(SelectableText), findsOneWidget);
    expect(find.textContaining('CameraAccessDenied'), findsOneWidget);
    expect(find.byKey(const ValueKey('camera:back')), findsNothing);

    final finger = await tester.startGesture(tester.getCenter(recordButton));
    await settle(tester);
    await finger.up();
    expect(r.camera.calls, isNot(contains('start')));

    r.camera.errors.remove('open back');
    await tester.tap(find.byKey(const ValueKey('retry-camera')));
    await settle(tester);
    expect(find.byKey(const ValueKey('camera:back')), findsOneWidget);
    expect(find.textContaining('CameraAccessDenied'), findsNothing);
    expect(find.byKey(const ValueKey('retry-camera')), findsNothing);
  });

  testWidgets('9. 錄影中出錯 → 顯示完整錯誤，不卡在錄影中', (tester) async {
    final r = PageRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    final finger = await tester.startGesture(tester.getCenter(recordButton));
    await settle(tester);
    r.camera.errors['stop'] = Exception('收檔失敗 -1');
    await finger.up();
    await settle(tester);
    expect(find.text('錄影中'), findsNothing);
    expect(find.textContaining('收檔失敗 -1'), findsOneWidget);
    expect(find.byKey(const ValueKey('retry-camera')), findsOneWidget);
  });

  testWidgets('11. 錄影中切到背景 → 存下並提示；回到前景 → 相機畫面回來', (tester) async {
    final r = PageRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    final finger = await tester.startGesture(tester.getCenter(recordButton));
    await settle(tester);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await settle(tester);
    expect(find.text('錄影中'), findsNothing);
    expect(find.byKey(const ValueKey('camera:back')), findsNothing);
    expect(r.store.stored, hasLength(1));
    expect(find.textContaining('錄影被中斷，已存下 3.0 秒'), findsOneWidget);
    expect(r.camera.openHandles, isEmpty);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(find.byKey(const ValueKey('camera:back')), findsOneWidget);
    expect(find.text('錄影中'), findsNothing);
    await finger.up();
    await settle(tester);
    expect(r.camera.calls.where((c) => c == 'start'), hasLength(1));
  });

  testWidgets('12. 沒權限：說明缺哪個、怎麼打開；只是對話框回來不重問；離開 app 再回來才重開', (tester) async {
    final r = PageRig();
    r.camera.errors['open back'] = CameraPermissionException(
      CameraPermission.camera,
      'Camera access permission was denied.',
    );
    await tester.pumpWidget(r.app);
    await settle(tester);
    expect(find.textContaining('「相機」'), findsOneWidget);
    expect(find.textContaining('設定'), findsOneWidget);

    // 對話框式的 inactive → resumed
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(r.camera.calls.where((c) => c == 'open back'), hasLength(1));

    // 到設定打開權限：inactive → hidden → paused → … → resumed
    r.camera.errors.remove('open back');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(find.byKey(const ValueKey('camera:back')), findsOneWidget);
    expect(find.textContaining('「相機」'), findsNothing);
  });

  testWidgets('10. 兩根手指：第二根按錄影鈕不影響，放開第二根不會停', (tester) async {
    final r = PageRig();
    await tester.pumpWidget(r.app);
    await settle(tester);
    final first = await tester.startGesture(
      tester.getCenter(recordButton),
      pointer: 1,
    );
    await settle(tester);
    final second = await tester.startGesture(
      tester.getCenter(recordButton),
      pointer: 2,
    );
    await second.up();
    await settle(tester);
    expect(find.text('錄影中'), findsOneWidget);
    await first.up();
    await settle(tester);
    expect(find.text('錄影中'), findsNothing);
    expect(r.camera.calls.where((c) => c == 'start'), hasLength(1));
  });

  group('13. 手機橫拿：版面不動，圖示和短字原地轉正（像手機內建相機）', () {
    double turnsOf(WidgetTester tester, Finder finder) => tester
        .widget<AnimatedRotation>(
          find
              .ancestor(of: finder, matching: find.byType(AnimatedRotation))
              .first,
        )
        .turns;

    final switchIcon = find.byIcon(Icons.cameraswitch);
    final editorIcon = find.byIcon(Icons.video_library);

    testWidgets('a. 直拿不轉；往右轉、往左轉、倒拿各轉到對的角度', (tester) async {
      final r = PageRig();
      await tester.pumpWidget(r.app);
      await settle(tester);
      expect(turnsOf(tester, switchIcon), 0);
      expect(turnsOf(tester, editorIcon), 0);

      for (final (degrees, turns) in [
        (90, -0.25),
        (180, 0.5),
        (270, 0.25),
        (0, 0.0),
      ]) {
        r.orientation.emit(degrees);
        await settle(tester);
        expect(turnsOf(tester, switchIcon), turns, reason: '$degrees 度');
        expect(turnsOf(tester, editorIcon), turns, reason: '$degrees 度');
      }
    });

    testWidgets('b. 錄影鈕和兩個按鈕的位置不變', (tester) async {
      final r = PageRig();
      await tester.pumpWidget(r.app);
      await settle(tester);
      final before = [
        tester.getCenter(recordButton),
        tester.getCenter(switchButton),
        tester.getCenter(find.byKey(const ValueKey('open-editor'))),
      ];
      r.orientation.emit(270);
      await tester.pumpAndSettle();
      expect([
        tester.getCenter(recordButton),
        tester.getCenter(switchButton),
        tester.getCenter(find.byKey(const ValueKey('open-editor'))),
      ], before);
    });

    testWidgets('c. 錄影中的字（錄影中、秒數）也轉正', (tester) async {
      final r = PageRig();
      await tester.pumpWidget(r.app);
      await settle(tester);
      r.orientation.emit(90);
      await settle(tester);
      final finger = await tester.startGesture(tester.getCenter(recordButton));
      await settle(tester);
      expect(turnsOf(tester, find.text('錄影中')), -0.25);
      expect(turnsOf(tester, find.textContaining('/ 1:00')), -0.25);
      await finger.up();
      await settle(tester);
    });

    testWidgets('d. 左轉橫拿按下：相機收到左轉', (tester) async {
      final r = PageRig();
      await tester.pumpWidget(r.app);
      await settle(tester);
      r.orientation.emit(270);
      await settle(tester);
      final finger = await tester.startGesture(tester.getCenter(recordButton));
      await settle(tester);
      await finger.up();
      await settle(tester);
      expect(r.camera.startOrientations, [DeviceOrientation.landscapeLeft]);
    });

    testWidgets('e. 讀不到感應器：顯示完整錯誤，照樣可以錄', (tester) async {
      final r = PageRig();
      await tester.pumpWidget(r.app);
      await settle(tester);
      r.orientation.fail(StateError('no_sensor：這支手機讀不到方向感應器'));
      await settle(tester);
      expect(find.textContaining('讀不到手機方向'), findsOneWidget);
      expect(find.textContaining('no_sensor：這支手機讀不到方向感應器'), findsOneWidget);

      final finger = await tester.startGesture(tester.getCenter(recordButton));
      await settle(tester);
      expect(find.text('錄影中'), findsOneWidget);
      await finger.up();
      await settle(tester);
      expect(r.camera.startOrientations, [DeviceOrientation.portraitUp]);
    });
  });
}
