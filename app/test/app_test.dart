import 'package:app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ui/fake_camera_app.dart';
import 'ui/fake_export.dart';
import 'ui/fake_trim.dart';

void main() {
  testWidgets('打開 app，先看到拍攝頁；滑到左邊的剪輯頁有「從相簿選影片」按鈕', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [...trimOverrides(), fakeExport(), ...cameraOverrides()],
        child: const MainApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('record-button')), findsOneWidget);
    expect(find.text('從相簿選影片'), findsNothing);

    await openEditorPage(tester);
    expect(find.text('cutlog'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '從相簿選影片'), findsOneWidget);
  });
}
