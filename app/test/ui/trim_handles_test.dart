import 'package:app/logic/clip.dart';
import 'package:app/ui/edit_controller.dart';
import 'package:app/ui/import_controller.dart';
import 'package:app/ui/sequence_controller.dart';
import 'package:app/ui/timeline_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/logic/trim.dart';
import 'package:app/ui/still_player_factory.dart';

import 'fake_preview_player.dart';
import 'unified_timeline_test.dart' hide main;

// 時間軸：a 5 秒（0～300 格）、b 9 秒（原片第 60～600 格）。原片都是 864 格（14.4 秒）。
// 紅線固定在中間，所以先把紅線放到要拖的那條邊，手指拖的範圍才在畫面內。

Finder handle(String side) => find.byKey(ValueKey('trim-$side'));

/// 抓把手拖 [dx] 點（1 點 = 1 格）。手指一按到把手就算開始拖，
/// 邊緣實際移動的就是 [dx]。
Future<TestGesture> grab(WidgetTester tester, String side) async =>
    tester.startGesture(tester.getCenter(handle(side)));

Future<void> dragHandle(WidgetTester tester, String side, double dx) async {
  final g = await grab(tester, side);
  await g.moveBy(Offset(dx, 0));
  await settle(tester);
  await g.up();
  await settle(tester);
}

void main() {
  group('把手出現的時機', () {
    testWidgets('沒選取沒有把手；選了才有；再點同一段、點空白處都會收掉', (tester) async {
      await openApp(tester);
      expect(handle('left'), findsNothing);
      expect(handle('right'), findsNothing);
      await select(tester, 0);
      expect(handle('left'), findsOneWidget);
      expect(handle('right'), findsOneWidget);
      await select(tester, 0);
      expect(handle('left'), findsNothing);

      await select(tester, 0);
      // 時間軸最前面的空白
      await tester.tapAt(
        tester.getTopLeft(find.byKey(const ValueKey('clip-strip'))) +
            const Offset(5, 5),
      );
      await settle(tester);
      expect(selected(tester), isNull);
      expect(handle('left'), findsNothing);
    });

    testWidgets('分割、刪除之後選取沒了，把手也沒了', (tester) async {
      await openApp(tester);
      await select(tester, 1);
      await lineAt(tester, 480);
      await press(tester, 'split');
      expect(handle('right'), findsNothing);
    });

    testWidgets('打不開的段（存檔不合理）：選了也沒有把手，但可以刪', (tester) async {
      await openApp(
        tester,
        clips: const [
          Clip(file: '/data/a.mp4', start: 0, end: 5000),
          b,
        ],
      );
      await select(tester, 0);
      expect(handle('right'), findsNothing);
    });
  });

  group('拖右邊', () {
    testWidgets('往內拖 60 格：變短，選取留著，紅線在最後一格，復原回來', (tester) async {
      await openApp(tester);
      await select(tester, 0);
      await lineAt(tester, 300);
      await dragHandle(tester, 'right', -60);
      expect(kinds(), ['video 0-240', 'video 60-600']);
      expect(selected(tester), 0);
      expect(playhead(tester), 239);
      expect(handle('right'), findsOneWidget);

      await press(tester, 'undo');
      expect(kinds(), ['video 0-300', 'video 60-600']);
    });

    testWidgets('往外拖：拉長，原片後面接著用', (tester) async {
      await openApp(tester);
      await select(tester, 0);
      await lineAt(tester, 300);
      await dragHandle(tester, 'right', 100);
      expect(kinds(), ['video 0-400', 'video 60-600']);
    });

    testWidgets('拖過原片結尾就停住', (tester) async {
      await openApp(tester);
      await select(tester, 1);
      await lineAt(tester, 840);
      await dragHandle(tester, 'right', 300);
      expect(kinds().last, 'video 60-864');
    });

    testWidgets('縮到最短 6 格就停', (tester) async {
      await openApp(tester);
      await select(tester, 0);
      await lineAt(tester, 300);
      await dragHandle(tester, 'right', -299);
      expect(kinds().first, 'video 0-6');
    });

    testWidgets('拖到原位放手：沒有新的復原步驟，選取還在', (tester) async {
      await openApp(tester);
      await select(tester, 0);
      await lineAt(tester, 300);
      final g = await grab(tester, 'right');
      await g.moveBy(const Offset(45, 0));
      await g.moveBy(const Offset(-45, 0)); // 回到按下去的位置 = 原位
      await settle(tester);
      await g.up();
      await settle(tester);
      expect(kinds(), ['video 0-300', 'video 60-600']);
      expect(selected(tester), 0);
      expect(container(tester).read(sequenceControllerProvider).scrub, isNull);
      expect(
        container(tester).read(timelineControllerProvider).canUndo,
        isFalse,
      );
    });

    testWidgets('拖的過程：預覽跟著、總長即時變，放手後歸零', (tester) async {
      await openApp(tester);
      await select(tester, 0);
      await lineAt(tester, 300);
      final g = await grab(tester, 'right');
      await g.moveBy(const Offset(-60, 0));
      await settle(tester);
      final c = container(tester);
      expect(c.read(trimTotalProvider), 840 - 60);
      expect(c.read(sequenceControllerProvider).scrub, 239);
      await g.up();
      await settle(tester);
      expect(c.read(trimTotalProvider), isNull);
    });
  });

  group('拖的時候預覽新畫面', () {
    testWidgets('右邊往外拉過原本的結尾：預覽用原片第 399 格，放手後收掉', (tester) async {
      await openApp(tester);
      await select(tester, 0);
      await lineAt(tester, 300);
      final g = await grab(tester, 'right');
      await g.moveBy(const Offset(100, 0));
      await settle(tester);
      final c = container(tester);
      expect(c.read(sequenceControllerProvider).scrubSource, (0, 399));
      // 拉到原片盡頭（864 格）就停在最後一格
      await g.moveBy(const Offset(900, 0));
      await settle(tester);
      expect(c.read(sequenceControllerProvider).scrubSource, (0, 863));
      await g.up();
      await settle(tester);
      expect(c.read(sequenceControllerProvider).scrubSource, isNull);
    });

    testWidgets('左邊往外拉過原本的開頭：預覽用新的第一格', (tester) async {
      await openApp(tester);
      await select(tester, 1);
      await lineAt(tester, 300);
      final g = await grab(tester, 'left');
      await g.moveBy(const Offset(-30, 0));
      await settle(tester);
      expect(container(tester).read(sequenceControllerProvider).scrubSource, (
        1,
        30,
      ));
      await g.up();
      await settle(tester);
    });
  });

  group('按住把手', () {
    testWidgets('按住超過 0.5 秒再拖：照樣是改長短，不會變成換順序', (tester) async {
      await openApp(tester);
      await select(tester, 0);
      await lineAt(tester, 300);
      final g = await grab(tester, 'right');
      await tester.pump(const Duration(milliseconds: 800));
      await g.moveBy(const Offset(-60, 0));
      await settle(tester);
      expect(container(tester).read(sequenceControllerProvider).scrubSource, (
        0,
        239,
      ));
      await g.up();
      await settle(tester);
      expect(kinds(), ['video 0-240', 'video 60-600']);
    });
  });

  group('拖左邊', () {
    testWidgets('往內拖：開頭往後，結尾不動；紅線在第一格', (tester) async {
      await openApp(tester);
      await select(tester, 1);
      await lineAt(tester, 300);
      await dragHandle(tester, 'left', 60);
      expect(kinds(), ['video 0-300', 'video 120-600']);
      expect(selected(tester), 1);
      expect(playhead(tester), 300);
    });

    testWidgets('往外拖：把剪掉的開頭拉回來；拖過 0 就停', (tester) async {
      await openApp(tester);
      await select(tester, 1);
      await lineAt(tester, 300);
      await dragHandle(tester, 'left', -30);
      expect(kinds(), ['video 0-300', 'video 30-600']);
      await select(tester, 1);
      await select(tester, 1);
      await lineAt(tester, 300);
      await dragHandle(tester, 'left', -200);
      expect(kinds().last, 'video 0-600');
    });

    testWidgets('第一段拖開頭：也能縮短', (tester) async {
      await openApp(tester);
      await select(tester, 0);
      await lineAt(tester, 0);
      await dragHandle(tester, 'left', 100);
      expect(kinds().first, 'video 100-300');
    });
  });

  group('變速、靜止段', () {
    testWidgets('2 倍的段：照時間軸上看到的長度拖', (tester) async {
      await openApp(
        tester,
        clips: const [
          Clip(file: '/data/a.mp4', start: 0, end: 300, speed: 200),
          b,
        ],
      );
      await select(tester, 0);
      await lineAt(tester, 150);
      await dragHandle(tester, 'right', -50);
      expect(kinds().first, 'video 0-200 x200');
    });

    testWidgets('照片：沒有上限，兩邊都只改長度', (tester) async {
      await openApp(
        tester,
        clips: [Clip.photo('/data/p.jpg', frames: 180), b],
        extra: [
          // 照片的預覽圖要靠 FFmpeg 轉，測試裡換成假的靜止播放器
          stillPlayerFactoryProvider.overrideWithValue(
            (clip) => FakePreviewPlayer(
              clip.file,
              duration: frameToDuration(clip.end),
            ),
          ),
        ],
      );
      await select(tester, 0);
      await lineAt(tester, 180);
      await dragHandle(tester, 'right', 100);
      expect(kinds().first, 'photo 0-280');
      await select(tester, 0);
      await select(tester, 0);
      await lineAt(tester, 0);
      await dragHandle(tester, 'left', -100);
      expect(kinds().first, 'photo 0-380');
    });
  });

  group('手指靠邊自動捲', () {
    testWidgets('按住靠邊：長度繼續長', (tester) async {
      await openApp(tester);
      await select(tester, 0);
      await lineAt(tester, 300);
      final g = await grab(tester, 'right');
      await g.moveBy(const Offset(380, 0)); // 移到螢幕右邊緣附近
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await settle(tester);
      final end = store.stored!.first.end;
      expect(end, greaterThan(300 + 380));
      expect(end, lessThanOrEqualTo(864));
    });
  });

  group('其他', () {
    testWidgets('點空白處取消選取，播放照舊；點按鈕不會取消', (tester) async {
      await openApp(tester);
      await select(tester, 1);
      await tester.tap(find.byKey(const ValueKey('sequence-play')));
      await settle(tester);
      expect(selected(tester), 1);
      expect(
        container(tester).read(sequenceControllerProvider).playing,
        isTrue,
      );
      await tester.tapAt(
        tester.getTopLeft(find.byKey(const ValueKey('clip-strip'))) +
            const Offset(5, 5),
      );
      await settle(tester);
      expect(selected(tester), isNull);
      expect(
        container(tester).read(sequenceControllerProvider).playing,
        isTrue,
      );
    });

    testWidgets('沒選取時點空白處：什麼都不發生', (tester) async {
      await openApp(tester);
      await tester.tapAt(
        tester.getTopLeft(find.byKey(const ValueKey('clip-strip'))) +
            const Offset(5, 5),
      );
      await settle(tester);
      expect(selected(tester), isNull);
      expect(container(tester).read(editControllerProvider).error, isNull);
    });

    testWidgets('在空白處滑動不算點，不取消選取', (tester) async {
      await openApp(tester);
      await select(tester, 1);
      await tester.dragFrom(
        tester.getTopLeft(find.byKey(const ValueKey('clip-strip'))) +
            const Offset(5, 5),
        const Offset(30, 0),
      );
      await settle(tester);
      expect(selected(tester), 1);
    });

    testWidgets('匯入新片段後馬上有把手', (tester) async {
      await openApp(tester);
      await tester.tap(find.text('從相簿匯入'));
      await settle(tester);
      expect(
        container(tester).read(importControllerProvider),
        isA<ImportLoaded>(),
      );
      expect(handle('right'), findsOneWidget);
    });
  });
}
