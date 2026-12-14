import 'package:app/logic/clip.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'text_helpers.dart';

// A 10 秒（0～600 格）、B 4 秒（600～840 格）；片尾 840
const a = Clip(file: '/v/rec_1.mp4', start: 0, end: 600);
const b = Clip(file: '/v/rec_2.mp4', start: 0, end: 240);
const ab = TimelineData(clips: [a, b]);

void main() {
  group('新增文字', () {
    test('紅線在中間：從紅線開始 3 秒，白字置中有陰影、在畫面正中間', () {
      final d = ab.addText(300, text: '哈囉');
      expect(spans(d), ['哈囉 300-480 t0']);
      final item = d.texts.single;
      expect(item.clip, 0);
      expect(item.look.color, 0xFFFFFF);
      expect(item.look.align, TextAlignment.center);
      expect(item.look.shadow, isTrue);
      expect([item.look.x, item.look.y], [0.5, 0.5]);
    });

    test('紅線在 0', () {
      expect(spans(ab.addText(0, text: 'x')), ['x 0-180 t0']);
    });

    test('紅線在 B 開頭（接縫）：算 B 的', () {
      final d = ab.addText(600, text: 'x');
      expect(spans(d), ['x 600-780 t0']);
      expect(d.texts.single.clip, 1);
    });

    test('離片尾不到 3 秒：截到片尾', () {
      expect(spans(ab.addText(720, text: 'x')), ['x 720-840 t0']);
      expect(spans(ab.addText(834, text: 'x')), ['x 834-840 t0']);
    });

    test('離片尾不到 0.1 秒、或在片尾：不能加', () {
      expect(() => ab.addText(835, text: 'x'), throwsA(isA<TextException>()));
      expect(() => ab.addText(840, text: 'x'), throwsA(isA<TextException>()));
    });

    test('沒有片段：不能加', () {
      expect(
        () => const TimelineData().addText(0, text: 'x'),
        throwsA(isA<TextException>()),
      );
    });

    test('文字是空的：不能加', () {
      expect(() => ab.addText(0, text: ''), throwsA(isA<TextException>()));
    });

    test('套用指定的樣式', () {
      const look = TextLook(color: 0xFFD400, y: 0.9, size: 40);
      final d = ab.addText(0, text: 'x', look: look);
      expect(d.texts.single.look.color, 0xFFD400);
      expect(d.texts.single.look.y, 0.9);
      expect(d.texts.single.look.size, 40);
    });

    test('變速的段：從紅線那格開始，不差一格（0.5 倍速、1.5 倍速）', () {
      for (final speed in [50, 150]) {
        final d = TimelineData(
          clips: [
            a.copyWith(speed: speed),
            b,
          ],
        ).addText(301, text: 'x');
        expect(d.spanOf(d.texts.single).start, 301, reason: '速度 $speed');
        expect(d.spanOf(d.texts.single).end, 481, reason: '速度 $speed');
      }
    });
  });

  group('放在哪一條軌', () {
    test('空的 → 第 1 條；重疊 → 第 2 條', () {
      final d = put(ab, [('一', 300), ('二', 400)]);
      expect(spans(d), ['一 300-480 t0', '二 400-580 t1']);
    });

    test('頭尾剛好相接不算重疊', () {
      final d = put(ab, [('一', 300), ('二', 480)]);
      expect(spans(d), ['一 300-480 t0', '二 480-660 t0']);
    });

    test('上面的軌中間有空檔放得下：放回較上面的軌', () {
      final d = put(ab, [('一', 0), ('二', 100), ('三', 400), ('四', 200)]);
      expect(
        spans(d),
        ['一 0-180 t0', '三 400-580 t0', '二 100-280 t1', '四 200-380 t0']..sort(),
      );
    });

    test('上面兩條都放不下 → 第 3 條', () {
      final d = put(ab, [('一', 0), ('二', 100), ('三', 400), ('四', 150)]);
      expect(spans(d), contains('四 150-330 t2'));
    });
  });

  group('搬動時間', () {
    test('不能小於 0、不能超過片尾', () {
      final d = put(ab, [('x', 300)]);
      expect(spans(d.moveText(0, -50)), ['x 0-180 t0']);
      expect(spans(d.moveText(0, 800)), ['x 660-840 t0']);
    });

    test('撞到同一條軌的別句：停在撞到的位置（不會跳過去）', () {
      final d = put(ab, [('x', 0), ('y', 300)]);
      final x = indexOf(d, 'x');
      final y = indexOf(d, 'y');
      expect(spans(d.moveText(x, 250)), ['x 120-300 t0', 'y 300-480 t0']);
      expect(spans(d.moveText(x, 600)), ['x 120-300 t0', 'y 300-480 t0']);
      expect(spans(d.moveText(y, 100)), ['x 0-180 t0', 'y 180-360 t0']);
    });

    test('別條軌的不算撞到', () {
      final d = put(ab, [('x', 0), ('z', 100)]);
      expect(spans(d.moveText(indexOf(d, 'x'), 150)), [
        'x 150-330 t0',
        'z 100-280 t1',
      ]);
    });

    test('搬到 B 上就跟著 B：之後刪掉 A，文字往前移 A 的長度', () {
      final d = put(ab, [('x', 0)]).moveText(0, 620);
      expect(d.texts.single.clip, 1);
      expect(spans(d), ['x 620-800 t0']);
      expect(spans(d.removeClip(0, a)), ['x 20-200 t0']);
    });
  });

  group('拖邊緣', () {
    test('右邊：拉長、縮到最短 6 格、不超過片尾', () {
      final d = put(ab, [('x', 300)]);
      expect(spans(d.resizeText(0, fromStart: false, frame: 500)), [
        'x 300-500 t0',
      ]);
      expect(spans(d.resizeText(0, fromStart: false, frame: 302)), [
        'x 300-306 t0',
      ]);
      expect(spans(d.resizeText(0, fromStart: false, frame: 900)), [
        'x 300-840 t0',
      ]);
    });

    test('左邊：最短 6 格、不能小於 0', () {
      final d = put(ab, [('x', 300)]);
      expect(spans(d.resizeText(0, fromStart: true, frame: 478)), [
        'x 474-480 t0',
      ]);
      expect(spans(d.resizeText(0, fromStart: true, frame: -10)), [
        'x 0-480 t0',
      ]);
    });

    test('左邊拖到前一段：改跟著前一段', () {
      final d = put(ab, [
        ('x', 650),
      ]).resizeText(0, fromStart: true, frame: 550);
      expect(d.texts.single.clip, 0);
      expect(spans(d), ['x 550-830 t0']);
    });

    test('不能撞到同一條軌的別句', () {
      final d = put(ab, [('x', 0), ('y', 300)]);
      expect(
        spans(d.resizeText(indexOf(d, 'x'), fromStart: false, frame: 400)),
        ['x 0-300 t0', 'y 300-480 t0'],
      );
      expect(
        spans(d.resizeText(indexOf(d, 'y'), fromStart: true, frame: 100)),
        ['x 0-180 t0', 'y 180-480 t0'],
      );
    });
  });

  group('刪除、改內容', () {
    test('刪掉一句，其他不動', () {
      final d = put(ab, [('x', 0), ('y', 300)]);
      expect(spans(d.removeText(indexOf(d, 'x'))), ['y 300-480 t0']);
    });

    test('改文字和樣式：時間和軌不變', () {
      final d = put(ab, [('x', 300)]).updateText(
        0,
        text: '新的字',
        look: const TextLook(color: 0xFF0000, x: 0.1),
      );
      expect(spans(d), ['新的字 300-480 t0']);
      expect(d.texts.single.look.color, 0xFF0000);
      expect(d.texts.single.look.x, 0.1);
    });

    test('改成空字串：不能改（要刪掉請用刪除）', () {
      final d = put(ab, [('x', 300)]);
      expect(() => d.updateText(0, text: ''), throwsA(isA<TextException>()));
    });

    test('沒有那一句：丟錯', () {
      expect(() => ab.removeText(0), throwsA(isA<TextException>()));
      expect(() => ab.moveText(0, 10), throwsA(isA<TextException>()));
    });
  });
}
