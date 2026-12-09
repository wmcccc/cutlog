import 'package:app/media/camera_session.dart';
import 'package:app/media/exporter.dart' show CleanupReport;
import 'package:app/ui/home_shell.dart';
import 'package:app/ui/recording_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_camera_device.dart';

/// 開整個 app 的測試用：相機用假的、不碰真的快取資料夾。
List<Override> cameraOverrides([FakeCameraDevice? camera]) => [
  cameraSessionProvider.overrideWithValue(
    CameraSession(camera ?? FakeCameraDevice()),
  ),
  cameraLeftoverCleanerProvider.overrideWithValue(
    () async => const CleanupReport(deleted: [], failures: []),
  ),
];

/// 開 app 先看到拍攝頁；測剪輯功能的測試先滑到剪輯頁（從左往右滑）。
Future<void> openEditorPage(WidgetTester tester) async {
  await tester.fling(find.byType(PageView), const Offset(500, 0), 2000);
  await tester.pumpAndSettle();
}
