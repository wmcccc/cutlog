import 'package:app/logic/clip.dart';
import 'package:app/main.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/preview_controller.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_camera_app.dart';
import 'fake_export.dart';
import 'fake_preview_player.dart';
import 'fake_thumbs.dart';
import '../media/fake_content_videos.dart';
import 'fake_trim.dart';
import 'fake_video_picker.dart';

const pathA = '/data/a.mp4';

late FakeTimelineStore store;
late FakeVideoKeeper keeper;
late FakeContentVideos content;
late FakePlayerFactory players;

/// 開整個 app（含開 app 時的讀回）。影片 14.400 秒。
Future<void> openApp(
  WidgetTester tester, {
  Duration playerLength = const Duration(milliseconds: 14400),
}) async {
  players = FakePlayerFactory(
    (s) => FakePreviewPlayer(s, duration: playerLength),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        videoPickerProvider.overrideWithValue(
          FakeVideoPicker(() async => pathA),
        ),
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (a, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => okResult(args, probeJson()),
          ),
        ),
        previewPlayerFactoryProvider.overrideWithValue(players.call),
        thumbStoreProvider.overrideWithValue(FakeThumbStore()),
        thumbStarterProvider.overrideWithValue(FakeThumbStarter().call),
        ...trimOverrides(store: store, keeper: keeper, content: content),
        fakeExport(),
        ...cameraOverrides(),
      ],
      child: const MainApp(),
    ),
  );
  await tester.pumpAndSettle();
  await openEditorPage(tester);
}

Future<void> tap(WidgetTester tester, String label) async {
  final button = find.widgetWithText(FilledButton, label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> moveTo(WidgetTester tester, int ms) async {
  players.single.advanceTo(Duration(milliseconds: ms));
  await tester.pumpAndSettle();
}

FilledButton buttonOf(WidgetTester tester, String label) =>
    tester.widget(find.widgetWithText(FilledButton, label));

void main() {
  setUp(() {
    store = FakeTimelineStore();
    keeper = FakeVideoKeeper();
    content = FakeContentVideos();
  });

  testWidgets('還沒選影片 → 沒有剪點按鈕', (tester) async {
    await openApp(tester);
    expect(find.text('設為開頭'), findsNothing);
    expect(find.text('設為結尾'), findsNothing);
  });

  testWidgets('選好影片顯示整支；按兩個按鈕會更新秒數並存檔', (tester) async {
    await openApp(tester);
    await tap(tester, '從相簿匯入');
    expect(find.text('開頭：0.000 秒　結尾：14.400 秒'), findsOneWidget);

    await moveTo(tester, 2000);
    await tap(tester, '設為開頭');
    await moveTo(tester, 10000);
    await tap(tester, '設為結尾');

    expect(find.text('開頭：2.000 秒　結尾：10.000 秒'), findsOneWidget);
    expect(store.stored!.single.start, 120);
    expect(store.stored!.single.end, 600);
  });

  testWidgets('被拒絕時顯示原因', (tester) async {
    await openApp(tester);
    await tap(tester, '從相簿匯入');

    await tap(tester, '設為結尾'); // 位置 0

    expect(find.textContaining('開頭要在結尾之前'), findsOneWidget);
  });

  testWidgets('匯入的影片加不進時間軸 → 畫面有完整錯誤，影片放掉', (tester) async {
    await openApp(tester);
    store.saveError = StateError('磁碟滿了');

    await tap(tester, '從相簿匯入');

    expect(find.textContaining('加不進時間軸'), findsOneWidget);
    expect(find.textContaining('磁碟滿了'), findsOneWidget);
    expect(content.released, [pathA]);
  });

  testWidgets('拖動中按鈕停用', (tester) async {
    await openApp(tester);
    await tap(tester, '從相簿匯入');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold)),
    );

    await container.read(previewControllerProvider.notifier).startScrub();
    await tester.pumpAndSettle();

    expect(buttonOf(tester, '設為開頭').onPressed, isNull);
    expect(buttonOf(tester, '設為結尾').onPressed, isNull);
  });

  testWidgets('播放器長度跟影片資訊差超過 1 秒 → 兩個數字都顯示', (tester) async {
    await openApp(tester, playerLength: const Duration(milliseconds: 16000));
    await tap(tester, '從相簿匯入');

    expect(find.textContaining(RegExp('16.000 秒.*14.400 秒')), findsOneWidget);
  });

  testWidgets('差 1 秒以內不顯示', (tester) async {
    await openApp(tester, playerLength: const Duration(milliseconds: 15400));
    await tap(tester, '從相簿匯入');

    expect(find.textContaining('差超過 1 秒'), findsNothing);
  });

  testWidgets('開 app 不自動打開；點片段列的一格才打開，顯示那段的剪點（案例 43、27）', (tester) async {
    store.stored = [const Clip(file: pathA, start: 120, end: 600)];

    await openApp(tester);
    expect(find.textContaining('檔案：$pathA'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('clip-cell-0')));
    await tester.pumpAndSettle();

    expect(find.text('開頭：2.000 秒　結尾：10.000 秒'), findsOneWidget);
    expect(find.textContaining('檔案：$pathA'), findsOneWidget);
  });

  testWidgets('打開失敗和沒用到的影片都顯示出來（案例 32、51）', (tester) async {
    store.stored = [const Clip(file: pathA, start: 0, end: 9999)];
    keeper.leftoverFiles = ['/files/videos/video_old.mp4'];

    await openApp(tester);
    await tester.tap(find.byKey(const ValueKey('clip-cell-0')));
    await tester.pumpAndSettle();

    expect(find.textContaining('9999'), findsOneWidget);
    expect(find.textContaining('/files/videos/video_old.mp4'), findsOneWidget);
    expect(buttonOf(tester, '從相簿匯入').onPressed, isNotNull);
  });
}
