import 'dart:async';

import 'package:app/logic/clip.dart';
import 'package:app/ui/import_page.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/sequence_controller.dart';
import 'package:app/ui/thumbs_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../media/fake_content_videos.dart';
import '../media/fake_media_runner.dart';
import 'fake_export.dart';
import 'fake_preview_player.dart';
import 'fake_thumbs.dart';
import 'fake_video_picker.dart';
import 'fake_trim.dart';

// 時間軸：a 5 秒（0～300 格）、b 9 秒（從原片第 60 格到 600 格）。整條 840 格。
const a = Clip(file: '/data/a.mp4', start: 0, end: 300);
const b = Clip(file: '/data/b.mp4', start: 60, end: 600);

late FakeTimelineStore store;

Future<void> openApp(
  WidgetTester tester, {
  List<Clip> clips = const [a, b],
  List<Override> extra = const [],
}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  store = FakeTimelineStore()..stored = clips;
  final players = FakePlayerFactory(
    (s) => FakePreviewPlayer(s, duration: const Duration(milliseconds: 14400)),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mediaRunnerProvider.overrideWithValue(
          FakeMediaRunner(
            onFfmpeg: (args, c) async => throw StateError('不該執行 FFmpeg'),
            onProbe: (args) => okResult(args, probeJson()),
          ),
        ),
        thumbStoreProvider.overrideWithValue(FakeThumbStore()),
        thumbStarterProvider.overrideWithValue(FakeThumbStarter().call),
        ...trimOverrides(
          store: store,
          content: FakeContentVideos(),
          sequencePlayers: players,
        ),
        fakeExport(),
        ...extra,
        videoPickerProvider.overrideWithValue(
          FakeVideoPicker(() async => '/data/c.mp4'),
        ),
      ],
      child: const MaterialApp(home: ImportPage()),
    ),
  );
  await ProviderScope.containerOf(tester.element(find.byType(ImportPage)))
      .read(timelineControllerProvider.notifier)
      .load();
  await tester.pumpAndSettle();
}

ProviderContainer container(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byKey(const ValueKey('clip-strip'))),
);

bool enabled(WidgetTester tester, String key) =>
    tester.widget<TextButton>(find.byKey(ValueKey(key))).onPressed != null;

/// 拖動中畫面會一直更新，pumpAndSettle 等不到停；改成固定多 pump 幾次。
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> press(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await settle(tester);
}

/// 把紅線放到整條的第 [frame] 格（跟手指拖時間軸一樣的流程）。
Future<void> lineAt(WidgetTester tester, int frame) async {
  final c = container(tester).read(sequenceControllerProvider.notifier);
  // 播放器的動作要等畫面換好，所以不能直接 await，要邊 pump 邊等
  unawaited(c.startScrub());
  await settle(tester);
  c.scrubTo(frame);
  unawaited(c.endScrub());
  await settle(tester);
}

int playhead(WidgetTester tester) =>
    container(tester).read(sequenceControllerProvider).shownFrame;

int? selected(WidgetTester tester) =>
    switch (container(tester).read(importControllerProvider)) {
      ImportLoaded(:final index) => index,
      ImportFailed(:final index) => index,
      _ => null,
    };

Future<void> select(WidgetTester tester, int index) async {
  await tapClip(tester, index);
  await settle(tester);
}

List<String> kinds() => [
  for (final c in store.stored!)
    '${c.type.name} ${c.start}-${c.end}${c.speed == 100 ? '' : ' x${c.speed}'}',
];

void main() {
  testWidgets('只有一種畫面：沒有「回整條」和單段預覽，紅線一直在', (tester) async {
    await openApp(tester);
    expect(find.byKey(const ValueKey('playhead')), findsOneWidget);
    await select(tester, 1);
    expect(find.byKey(const ValueKey('playhead')), findsOneWidget);
    expect(find.byKey(const ValueKey('back-to-timeline')), findsNothing);
    expect(find.byKey(const ValueKey('preview-aspect')), findsNothing);
    expect(find.byType(Slider), findsNothing);
    expect(find.textContaining('解析度'), findsNothing);
  });

  group('分割切在紅線那一格', () {
    testWidgets('1 倍：紅線在第二段中間，不用先選就能切', (tester) async {
      await openApp(tester);
      await lineAt(tester, 480); // b 的原片第 60+180=240 格
      expect(selected(tester), isNull);
      expect(enabled(tester, 'split'), isTrue);
      await press(tester, 'split');
      expect(kinds(), ['video 0-300', 'video 60-240', 'video 240-600']);
      expect(playhead(tester), 480);
    });

    testWidgets('1.5 倍的段：切點照速度換算', (tester) async {
      await openApp(
        tester,
        clips: const [
          a,
          Clip(file: '/data/b.mp4', start: 60, end: 600, speed: 150),
        ],
      );
      await lineAt(tester, 450); // b 開頭後 150 格 ×1.5 = 225 → 原片第 285 格
      await press(tester, 'split');
      expect(kinds(), [
        'video 0-300',
        'video 60-285 x150',
        'video 285-600 x150',
      ]);
      expect(playhead(tester), 450);
    });

    testWidgets('正好在交界、整條最前、整條最後：不能按並寫原因', (tester) async {
      await openApp(tester);
      for (final frame in [0, 300, 840]) {
        await lineAt(tester, frame);
        expect(enabled(tester, 'split'), isFalse, reason: '第 $frame 格');
        expect(find.textContaining('不到 0.1 秒'), findsOneWidget);
      }
    });

    testWidgets('離頭不到 0.1 秒（6 格）不能按，剛好 6 格可以', (tester) async {
      await openApp(tester);
      await lineAt(tester, 305);
      expect(enabled(tester, 'split'), isFalse);
      await lineAt(tester, 306);
      expect(enabled(tester, 'split'), isTrue);
    });

    testWidgets('手指拖著時間軸時不能分割', (tester) async {
      await openApp(tester);
      await lineAt(tester, 480);
      final c = container(tester).read(sequenceControllerProvider.notifier);
      unawaited(c.startScrub());
      await settle(tester);
      c.scrubTo(500);
      await tester.pump();
      expect(enabled(tester, 'split'), isFalse);
      unawaited(c.endScrub());
      await settle(tester);
    });

    testWidgets('黑畫面、照片上也能分割', (tester) async {
      await openApp(
        tester,
        clips: [
          a,
          Clip.black(frames: 180),
          Clip.photo('/data/p.jpg', frames: 180),
        ],
      );
      await lineAt(tester, 300 + 90);
      await press(tester, 'split');
      expect(kinds().sublist(1, 3), ['black 0-90', 'black 90-180']);
    });
  });

  group('刪除、速度、音量：作用在選的那一段', () {
    testWidgets('沒選時三個鈕都不能按，寫「先點一段」', (tester) async {
      await openApp(tester);
      for (final key in ['delete', 'speed', 'volume']) {
        expect(enabled(tester, key), isFalse, reason: key);
      }
      expect(find.text('先點一段'), findsOneWidget);
    });

    testWidgets('選了第 1 段再把紅線拖到第 2 段：刪的是選的那段', (tester) async {
      await openApp(tester);
      await select(tester, 0);
      await lineAt(tester, 600);
      expect(selected(tester), 0);
      await press(tester, 'delete');
      expect(kinds(), ['video 60-600']);
      expect(selected(tester), isNull);
    });

    testWidgets('點一段選取、不動紅線；再點同一段取消', (tester) async {
      await openApp(tester);
      await lineAt(tester, 480);
      await select(tester, 1);
      expect(selected(tester), 1);
      expect(playhead(tester), 480);
      await select(tester, 1);
      expect(selected(tester), isNull);
      expect(playhead(tester), 480);
    });

    testWidgets('改速度：選取留著、紅線停在同一個畫面', (tester) async {
      await openApp(tester);
      await lineAt(tester, 480); // b 的原片第 240 格
      await select(tester, 1);
      await press(tester, 'speed');
      final slider = find.byKey(const ValueKey('speed-slider'));
      await tester.drag(slider, const Offset(400, 0));
      await settle(tester);
      final speed = store.stored![1].speed;
      expect(speed, greaterThan(100));
      expect(selected(tester), 1);
      // 原片第 240 格 = b 開頭後 (240-60)/speed 格
      expect(playhead(tester), 300 + (180 * 100 / speed).round());
    });
  });

  testWidgets('定格：作用在紅線那一段，不用先選', (tester) async {
    await openApp(tester);
    await lineAt(tester, 480);
    expect(enabled(tester, 'freeze'), isTrue);
    await press(tester, 'freeze');
    expect(kinds(), [
      'video 0-300',
      'video 60-240',
      'freeze 0-180',
      'video 240-600',
    ]);
    expect(selected(tester), isNull);
  });

  testWidgets('紅線在黑畫面上：定格不能按並寫原因', (tester) async {
    await openApp(tester, clips: [a, Clip.black(frames: 180)]);
    await lineAt(tester, 400);
    expect(enabled(tester, 'freeze'), isFalse);
    expect(find.text('黑畫面不能做定格'), findsOneWidget);
  });

  testWidgets('分割後取消選取；復原也取消選取', (tester) async {
    await openApp(tester);
    await select(tester, 0);
    await lineAt(tester, 480);
    await press(tester, 'split');
    expect(selected(tester), isNull);
    await select(tester, 0);
    await press(tester, 'undo');
    expect(selected(tester), isNull);
    expect(kinds(), ['video 0-300', 'video 60-600']);
  });

  testWidgets('選了一段也能匯出', (tester) async {
    await openApp(tester);
    await select(tester, 1);
    final export = find.widgetWithText(FilledButton, '匯出');
    expect(export, findsOneWidget);
    expect(tester.widget<FilledButton>(export).onPressed, isNotNull);
  });

  testWidgets('匯入新片段：選取它、紅線對準它的開頭', (tester) async {
    await openApp(tester);
    await lineAt(tester, 100);
    await tester.tap(find.widgetWithText(FilledButton, '從相簿匯入'));
    await settle(tester);
    expect(selected(tester), 2);
    expect(store.stored, hasLength(3));
    expect(playhead(tester), 840); // 原本整條 840 格，新的接在最後
  });
}
