/// 選片結果回來時沒有人在等（畫面中途被系統收掉過）：要跳出「請重選」（案例 100）。
library;

import 'dart:ui' as ui;

import 'package:app/ui/import_controller.dart';
import 'package:app/ui/pick_lost_watcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';

const message = '剛選的影片沒有加進來，請重選';

void main() {
  late FakeContentVideos content;

  setUp(() => content = FakeContentVideos());

  Widget app({Widget? child}) => ProviderScope(
    overrides: [contentVideosProvider.overrideWithValue(content)],
    child: MaterialApp(
      home: PickLostWatcher(child: child ?? const Text('拍攝頁')),
    ),
  );

  testWidgets('平常不跳對話框', (tester) async {
    await tester.pumpWidget(app());
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('通知來了：跳出說明，按「知道了」關掉', (tester) async {
    await tester.pumpWidget(app());
    content.pickLost!();
    await tester.pumpAndSettle();
    expect(find.textContaining(message), findsOneWidget);

    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('拍攝頁'), findsOneWidget);
  });

  testWidgets('點旁邊不會關掉（避免沒看到就消失）', (tester) async {
    await tester.pumpWidget(app());
    content.pickLost!();
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('已經開著別的頁面：蓋在最上面', (tester) async {
    await tester.pumpWidget(app());
    Navigator.of(tester.element(find.text('拍攝頁'))).push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('剪輯頁')),
      ),
    );
    await tester.pumpAndSettle();
    content.pickLost!();
    await tester.pumpAndSettle();
    expect(find.textContaining(message), findsOneWidget);
  });

  testWidgets('畫面收掉後不再聽', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpWidget(const SizedBox());
    expect(content.pickLost, isNull);
  });

  testWidgets('原生通知比畫面早到（app 整個被收掉過）：照樣跳出', (tester) async {
    // 手機上原生訊息的入口：還沒有人聽時 Flutter 會先留著
    ui.channelBuffers.push(
      'cutlog/content_videos',
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('pickLost'),
      ),
      (_) {},
    );
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: PickLostWatcher(child: Text('拍攝頁'))),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining(message), findsOneWidget);
  });
}
