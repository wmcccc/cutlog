import 'package:app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ui/fake_export.dart';
import 'ui/fake_trim.dart';

void main() {
  testWidgets('打開 app，首頁是匯入畫面，看得到「從相簿選影片」按鈕', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [...trimOverrides(), fakeExport()],
        child: const MainApp(),
      ),
    );

    expect(find.text('cutlog'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '從相簿選影片'), findsOneWidget);
  });
}
