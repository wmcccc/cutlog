/// 剪輯頁版面與片段列（specs/02-recording.md 6c 的畫面案例 22～32、80～82、86、93、95、96）。
library;

import 'package:app/logic/clip.dart';
import 'package:app/logic/timeline_json.dart';
import 'package:app/media/cover_maker.dart';
import 'package:app/ui/export_controller.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/import_page.dart';
import 'package:app/ui/preview_controller.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:app/ui/trim_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_media_runner.dart';
import 'fake_export.dart';
import 'fake_preview_player.dart';
import 'fake_thumbs.dart';
import 'fake_trim.dart';
import 'fake_video_picker.dart';

const recPath = '/videos/rec_100.mp4';
const impPath = '/videos/video_200.mp4';
const strange = '/sdcard/DCIM/long_file_name.mp4';

late FakeTimelineStore store;
late FakeVideoKeeper keeper;
late FakeCoverMaker covers;
late ProviderContainer container;

/// 路徑 → ffprobe 失敗訊息（有列才失敗）。
final probeFailures = <String, String>{};

Future<void> show(
  WidgetTester tester, {
  FakeExportController? export,
  Future<String?> Function()? picker,
}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...trimOverrides(store: store, keeper: keeper, covers: covers),
        fakeExport(export),
        videoPickerProvider.overrideWithValue(
          FakeVideoPicker(picker ?? () async => '/picked/p.mp4'),
        ),
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (a, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) {
              for (final entry in probeFailures.entries) {
                if (args.contains(entry.key)) {
                  return failedResult(args, output: entry.value);
                }
              }
              return okResult(args, probeJson());
            },
          ),
        ),
        previewPlayerFactoryProvider.overrideWithValue(
          FakePlayerFactory().call,
        ),
        thumbStoreProvider.overrideWithValue(FakeThumbStore()),
        thumbStarterProvider.overrideWithValue(FakeThumbStarter().call),
      ],
      child: const MaterialApp(home: ImportPage()),
    ),
  );
  container = ProviderScope.containerOf(
    tester.element(find.byType(ImportPage)),
  );
  await container.read(timelineControllerProvider.notifier).load();
  await tester.pumpAndSettle();
}

Finder cell(int i) => find.byKey(ValueKey('clip-cell-$i'));
Finder get importButton => find.widgetWithText(FilledButton, '從相簿匯入');

Clip rec(int n, {int start = 0, int end = 289}) =>
    Clip(file: '/videos/rec_$n.mp4', start: start, end: end);

BoxDecoration frameOf(WidgetTester tester, int i) {
  final container = tester.widget<Container>(
    find.descendant(of: cell(i), matching: find.byType(Container)).first,
  );
  return container.decoration! as BoxDecoration;
}

void main() {
  setUp(() {
    store = FakeTimelineStore();
    keeper = FakeVideoKeeper();
    covers = FakeCoverMaker();
    probeFailures.clear();
  });

  group('空的、壞的', () {
    testWidgets('22. 0 段：提示滑到拍攝頁或匯入', (tester) async {
      await show(tester);
      expect(find.textContaining('滑到拍攝頁開始拍，或從相簿匯入'), findsOneWidget);
      expect(cell(0), findsNothing);
    });

    testWidgets('23. 讀取失敗：完整錯誤可選取', (tester) async {
      store.loadError = const TimelineFormatException('壞掉的 JSON XYZ');
      await show(tester);
      final text = tester.widget<SelectableText>(
        find.byType(SelectableText).first,
      );
      expect(text.data, allOf(contains('讀不懂'), contains('壞掉的 JSON XYZ')));
    });

    testWidgets('80. 壞掉：有清空鈕，匯入停用', (tester) async {
      store.loadError = const TimelineFormatException('壞');
      await show(tester);
      expect(find.byKey(const ValueKey('clear-timeline')), findsOneWidget);
      expect(tester.widget<FilledButton>(importButton).onPressed, isNull);
    });

    testWidgets('82. 按清空要確認；取消＝什麼都不變', (tester) async {
      store.loadError = const TimelineFormatException('壞');
      await show(tester);

      await tester.tap(find.byKey(const ValueKey('clear-timeline')));
      await tester.pumpAndSettle();
      expect(find.text('清空時間軸？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      expect(store.saved, isEmpty);
      expect(find.byKey(const ValueKey('clear-timeline')), findsOneWidget);
    });

    testWidgets('83. 確認清空：錯誤消失、匯入恢復', (tester) async {
      store.loadError = const TimelineFormatException('壞');
      await show(tester);
      store.loadError = null;

      await tester.tap(find.byKey(const ValueKey('clear-timeline')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-clear')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('clear-timeline')), findsNothing);
      expect(store.stored, isEmpty);
      expect(tester.widget<FilledButton>(importButton).onPressed, isNotNull);
    });

    testWidgets('85. 清空失敗：顯示完整錯誤，畫面不變', (tester) async {
      store.loadError = const TimelineFormatException('壞');
      await show(tester);
      store.saveError = StateError('寫不進去 QQ');

      await tester.tap(find.byKey(const ValueKey('clear-timeline')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-clear')));
      await tester.pumpAndSettle();

      expect(find.textContaining('寫不進去 QQ'), findsOneWidget);
      expect(find.byKey(const ValueKey('clear-timeline')), findsOneWidget);
    });

    testWidgets('86. 匯出中清空鈕停用', (tester) async {
      store.loadError = const TimelineFormatException('壞');
      await show(
        tester,
        export: FakeExportController(
          const ExportState(checked: true, phase: ExportPhase.exporting),
        ),
      );
      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('clear-timeline')),
      );
      expect(button.onPressed, isNull);
    });
  });

  group('片段列', () {
    testWidgets('24. 3 段：照順序、剪後秒數、錄影／匯入／? 標記', (tester) async {
      store.stored = [
        rec(1), // 289 格
        Clip(file: impPath, start: 0, end: 10),
        const Clip(file: strange, start: 0, end: 3597),
      ];
      await show(tester);

      expect(
        find.descendant(of: cell(0), matching: find.text('4.8 秒')),
        findsOne,
      );
      expect(find.descendant(of: cell(0), matching: find.text('錄影')), findsOne);
      expect(
        find.descendant(of: cell(1), matching: find.text('0.2 秒')),
        findsOne,
      );
      expect(find.descendant(of: cell(1), matching: find.text('匯入')), findsOne);
      expect(
        find.descendant(of: cell(2), matching: find.text('60.0 秒')),
        findsOne,
      );
      expect(find.descendant(of: cell(2), matching: find.text('?')), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('25. 20 段可以左右捲到最後', (tester) async {
      store.stored = [for (var i = 0; i < 20; i++) rec(i)];
      await show(tester);
      expect(cell(19), findsNothing);

      await tester.drag(
        find.byKey(const ValueKey('clip-strip')),
        const Offset(-4000, 0),
      );
      await tester.pumpAndSettle();
      expect(cell(19), findsOneWidget);
    });

    testWidgets('26. 還沒點任何一段：提示、沒有剪點與匯出可用', (tester) async {
      store.stored = [rec(1)];
      await show(tester);
      expect(find.text('點下面的一段來打開'), findsOneWidget);
      expect(find.text('設為開頭'), findsNothing);
      final export = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '匯出'),
      );
      expect(export.onPressed, isNull);
    });

    testWidgets('27. 點一格：有框、預覽換成那段', (tester) async {
      store.stored = [rec(1), rec(2)];
      await show(tester);

      await tester.tap(cell(1));
      await tester.pumpAndSettle();

      expect(frameOf(tester, 1).border!.top.width, 3);
      expect(frameOf(tester, 0).border!.top.width, 1);
      expect(
        container.read(previewControllerProvider),
        isA<PreviewReady>().having((s) => s.path, 'path', '/videos/rec_2.mp4'),
      );
    });

    testWidgets('63. 做好的封面顯示在那一格；還沒做好的先不顯示', (tester) async {
      store.stored = [rec(1), rec(2)];
      await show(tester);
      expect(find.byKey(const ValueKey('clip-cover-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('clip-cover-1')), findsOneWidget);
    });

    testWidgets('69. 封面失敗：該格有記號、頁面上有完整錯誤', (tester) async {
      store.stored = [rec(1)];
      covers.errors['rec_1@0.jpg'] = const CoverException('封面 FFmpeg 輸出 KKK');
      await show(tester);
      expect(find.textContaining('封面 FFmpeg 輸出 KKK'), findsOneWidget);
      expect(
        find.descendant(
          of: cell(0),
          matching: find.byIcon(Icons.image_not_supported),
        ),
        findsOneWidget,
      );
    });

    testWidgets('28. 改剪點：那格的秒數跟著變', (tester) async {
      store.stored = [rec(1, end: 600)];
      await show(tester);
      await tester.tap(cell(0));
      await tester.pumpAndSettle();
      expect(find.text('10.0 秒'), findsOneWidget);

      await container
          .read(trimControllerProvider.notifier)
          .setStart(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      expect(find.text('5.0 秒'), findsOneWidget);
    });

    testWidgets('29. 錄新一段：多一格，框還在原段，打開的那段不受影響', (tester) async {
      store.stored = [rec(1)];
      await show(tester);
      await tester.tap(cell(0));
      await tester.pumpAndSettle();
      final before = container.read(trimControllerProvider) as TrimReady;

      await container.read(timelineControllerProvider.notifier).append(rec(2));
      await tester.pumpAndSettle();

      expect(cell(1), findsOneWidget);
      expect(frameOf(tester, 0).border!.top.width, 3);
      expect(frameOf(tester, 1).border!.top.width, 1);
      final after = container.read(trimControllerProvider) as TrimReady;
      expect(
        (after.index, after.clip.start, after.clip.end),
        (before.index, before.clip.start, before.clip.end),
      );
    });

    testWidgets('30. 匯出中不能點別格、不能匯入；結束後恢復', (tester) async {
      store.stored = [rec(1), rec(2)];
      final export = FakeExportController();
      await show(tester, export: export);

      export.show(
        const ExportState(checked: true, phase: ExportPhase.exporting),
      );
      await tester.pumpAndSettle();
      await tester.tap(cell(1));
      await tester.pumpAndSettle();
      expect(container.read(importControllerProvider), isA<ImportIdle>());
      expect(tester.widget<FilledButton>(importButton).onPressed, isNull);

      export.show(const ExportState(checked: true));
      await tester.pumpAndSettle();
      await tester.tap(cell(1));
      await tester.pumpAndSettle();
      expect(container.read(importControllerProvider), isA<ImportLoaded>());
      expect(tester.widget<FilledButton>(importButton).onPressed, isNotNull);
    });

    testWidgets('31. 長檔名、長錯誤不超出畫面', (tester) async {
      final longName = '/videos/${'很長的檔名' * 40}.mp4';
      store.stored = [Clip(file: longName, start: 0, end: 100)];
      probeFailures[longName] = '很長的錯誤 ' * 200;
      await show(tester);

      await tester.tap(cell(0));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('32. 打開失敗：預覽區完整錯誤、該格有錯誤記號', (tester) async {
      store.stored = [rec(1), rec(2)];
      probeFailures['/videos/rec_2.mp4'] = '檔案壞了 ZZZ';
      await show(tester);

      await tester.tap(cell(1));
      await tester.pumpAndSettle();

      expect(find.textContaining('檔案壞了 ZZZ'), findsOneWidget);
      expect(
        find.descendant(of: cell(1), matching: find.byIcon(Icons.error)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cell(0), matching: find.byIcon(Icons.error)),
        findsNothing,
      );
    });

    testWidgets('93. 匯入後片段列自動捲到最後', (tester) async {
      store.stored = [for (var i = 0; i < 20; i++) rec(i)];
      keeper.rename = (_) => '/videos/video_new.mp4';
      await show(tester);
      expect(cell(20), findsNothing);

      await tester.tap(importButton);
      await tester.pumpAndSettle();

      final opened = container.read(importControllerProvider);
      expect(
        opened,
        isA<ImportLoaded>(),
        reason: opened is ImportFailed ? opened.message : '$opened',
      );
      expect(cell(20), findsOneWidget);
      expect(frameOf(tester, 20).border!.top.width, 3);
    });

    testWidgets('95. 100 段只畫看得到的格子', (tester) async {
      store.stored = [for (var i = 0; i < 100; i++) rec(i)];
      await show(tester);
      expect(
        find
            .byWidgetPredicate(
              (w) =>
                  w.key is ValueKey &&
                  '${(w.key! as ValueKey).value}'.startsWith('clip-cell-'),
            )
            .evaluate()
            .length,
        lessThan(15),
      );
    });

    testWidgets('96. 路徑不在 app 資料夾：仍能打開、標「?」', (tester) async {
      store.stored = [const Clip(file: strange, start: 0, end: 100)];
      await show(tester);
      await tester.tap(cell(0));
      await tester.pumpAndSettle();
      expect(container.read(importControllerProvider), isA<ImportLoaded>());
      expect(find.descendant(of: cell(0), matching: find.text('?')), findsOne);
    });
  });
}
