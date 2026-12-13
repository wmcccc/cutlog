// 文字跟著片段走：錯了字會對到別的畫面，很難用眼睛發現。
import 'package:app/logic/clip.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'text_helpers.dart';

// A 10 秒（0～600）、B 4 秒（600～840）、C 照片 3 秒（840～1020）
const a = Clip(file: '/v/rec_1.mp4', start: 0, end: 600);
const b = Clip(file: '/v/rec_2.mp4', start: 0, end: 240);
final c = Clip.photo('/v/p.jpg', frames: 180);

void main() {
  group('刪除、換順序', () {
    // a 在 A 上；ab 開頭在 A、尾巴伸進 B；b 在 B 上；c 在照片上（截到片尾）
    late TimelineData d;
    setUp(() {
      d = put(TimelineData(clips: [a, b, c]), [
        ('a', 100),
        ('ab', 500),
        ('b', 650),
        ('c', 900),
      ]);
      expect(spans(d), [
        'a 100-280 t0',
        'ab 500-680 t0',
        'b 650-830 t1',
        'c 900-1020 t0',
      ]);
    });

    test('刪掉 B：B 上的刪掉；尾巴伸進 B 的不刪；後面的往前移 B 的長度', () {
      // c 移到 660-780 會跟 ab 撞在第 1 條，換到第 2 條
      expect(spans(d.removeClip(1, b)), [
        'a 100-280 t0',
        'ab 500-680 t0',
        'c 660-780 t1',
      ]);
    });

    test('刪掉 A：開頭在 A 的都刪掉', () {
      expect(spans(d.removeClip(0, a)), ['b 50-230 t1', 'c 300-420 t0']);
    });

    test('B 換到最前面：文字跟著它那段搬，其他照新位置算', () {
      expect(spans(d.moveClip(1, 0, b)), [
        'a 340-520 t0',
        'ab 740-920 t0',
        'b 50-230 t1',
        'c 900-1020 t1',
      ]);
    });

    test('照片換到最前面', () {
      expect(spans(d.moveClip(2, 0, c)), [
        'a 280-460 t0',
        'ab 680-860 t0',
        'b 830-1010 t1',
        'c 60-180 t0',
      ]);
    });

    test('畫面上的那段跟時間軸對不上：丟錯，不改', () {
      expect(() => d.removeClip(1, a), throwsA(isA<ClipException>()));
    });
  });

  group('剪頭尾', () {
    const ab = TimelineData(clips: [a, b]);

    test('產品規格的例子：10 秒片第 5～6 秒的字，剪掉前 3 秒後在第 2～3 秒', () {
      final d = put(const TimelineData(clips: [a]), [
        ('x', 300),
      ]).resizeText(0, fromStart: false, frame: 360);
      expect(spans(d), ['x 300-360 t0']);
      expect(spans(d.replaceClip(0, a.copyWith(start: 180))), ['x 120-180 t0']);
    });

    test('剪開頭剪到文字：切掉前面；整句剪掉或剩不到 6 格就刪', () {
      final d = put(ab, [('p', 100)]); // 100-280
      expect(spans(d.replaceClip(0, a.copyWith(start: 150))), ['p 0-130 t0']);
      expect(spans(d.replaceClip(0, a.copyWith(start: 274))), ['p 0-6 t0']);
      expect(spans(d.replaceClip(0, a.copyWith(start: 276))), isEmpty);
      expect(spans(d.replaceClip(0, a.copyWith(start: 280))), isEmpty);
    });

    test('剪結尾剪到文字：切掉後面；整句剪掉或剩不到 6 格就刪', () {
      final d = put(ab, [('p', 100)]);
      expect(spans(d.replaceClip(0, a.copyWith(end: 200))), ['p 100-200 t0']);
      expect(spans(d.replaceClip(0, a.copyWith(end: 106))), ['p 100-106 t0']);
      expect(spans(d.replaceClip(0, a.copyWith(end: 105))), isEmpty);
      expect(spans(d.replaceClip(0, a.copyWith(end: 100))), isEmpty);
    });

    test('把邊緣拖回來：已經切掉的不會自己長回來', () {
      final cut = put(ab, [('p', 100)]).replaceClip(0, a.copyWith(end: 200));
      expect(spans(cut.replaceClip(0, a)), ['p 100-200 t0']);
      final head = put(ab, [('p', 100)]).replaceClip(0, a.copyWith(start: 150));
      expect(spans(head.replaceClip(0, a)), ['p 150-280 t0']);
    });

    test('跨段的字：剪開頭那段的結尾不切它；剪到它開頭之前才刪', () {
      final d = put(ab, [('ab', 500)]); // 500-680
      expect(spans(d.replaceClip(0, a.copyWith(end: 550))), ['ab 500-680 t0']);
      expect(spans(d.replaceClip(0, a.copyWith(end: 500))), isEmpty);
    });

    test('拉長開頭：文字留在同一個畫面上（往後移）', () {
      final short = TimelineData(clips: [a.copyWith(start: 120), b]);
      final d = put(short, [('p', 100)]); // 原片 220～400
      expect(spans(d.replaceClip(0, a)), ['p 220-400 t0']);
    });
  });

  group('改速度', () {
    const ab = TimelineData(clips: [a, b]);
    late TimelineData d;
    setUp(() {
      d = put(ab, [('p', 100), ('b', 650)]);
    });

    test('2 倍速：這段的字變一半，後面段的字跟著移；改回原速完全一樣', () {
      final fast = d.replaceClip(0, a.copyWith(speed: 200));
      expect(spans(fast), ['b 350-530 t0', 'p 50-140 t0']);
      expect(spans(fast.replaceClip(0, a)), spans(d));
    });

    test('0.5 倍速：這段的字變兩倍長', () {
      expect(spans(d.replaceClip(0, a.copyWith(speed: 50))), [
        'b 1250-1430 t0',
        'p 200-560 t0',
      ]);
    });

    test('1.5 倍速（手機實測用過的速度）：四捨五入；改回原速完全一樣', () {
      final mid = d.replaceClip(0, a.copyWith(speed: 150));
      expect(spans(mid), ['b 450-630 t0', 'p 67-187 t0']);
      expect(spans(mid.replaceClip(0, a)), spans(d));
      // 來回好幾次也不累積誤差
      var again = mid;
      for (final s in [70, 200, 130, 50, 100]) {
        again = again.replaceClip(0, a.copyWith(speed: s));
      }
      expect(spans(again), spans(d));
    });

    test('縮完不到 6 格：刪掉', () {
      final short = put(ab, [
        ('s', 100),
      ]).resizeText(0, fromStart: false, frame: 106);
      expect(spans(short.replaceClip(0, a.copyWith(speed: 200))), isEmpty);
    });

    test('跨段的字整句一起伸縮（產品規格的例子：3～5 秒 → 1.5～2.5 秒）', () {
      final d = put(ab.replaceClip(0, a.copyWith(end: 240)), [
        ('ab', 180),
      ]).resizeText(0, fromStart: false, frame: 300);
      expect(spans(d), ['ab 180-300 t0']);
      expect(spans(d.replaceClip(0, a.copyWith(end: 240, speed: 200))), [
        'ab 90-150 t0',
      ]);
    });

    test('放慢後撞到同一條軌的字：換到下一條軌', () {
      final d = put(ab, [('ab', 500), ('b2', 700)]);
      expect(spans(d), ['ab 500-680 t0', 'b2 700-840 t0']);
      expect(spans(d.replaceClip(0, a.copyWith(speed: 50))), [
        'ab 1000-1360 t0',
        'b2 1300-1440 t1',
      ]);
    });
  });

  group('照片、黑白、定格拖邊緣：用「對著那段的第幾格」算', () {
    // A 0～600、照片 600～780；字 c 在照片的第 60～180 格
    late TimelineData d;
    setUp(() {
      d = put(TimelineData(clips: [a, c]), [('c', 660)]);
      expect(spans(d), ['c 660-780 t0']);
    });

    test('拖左邊縮短：剪掉前面', () {
      expect(spans(d.replaceClip(1, c.copyWith(end: 120), fromStart: true)), [
        'c 600-720 t0',
      ]);
      expect(spans(d.replaceClip(1, c.copyWith(end: 100), fromStart: true)), [
        'c 600-700 t0',
      ]);
    });

    test('拖左邊拉長：前面多出來，字往後移', () {
      expect(spans(d.replaceClip(1, c.copyWith(end: 240), fromStart: true)), [
        'c 720-840 t0',
      ]);
    });

    test('拖右邊縮短：剪掉後面', () {
      expect(spans(d.replaceClip(1, c.copyWith(end: 120))), ['c 660-720 t0']);
    });

    test('定格一樣', () {
      final f = Clip.freeze('/v/rec_1.mp4', at: 100, frames: 180);
      final df = put(TimelineData(clips: [a, f]), [('f', 660)]);
      expect(spans(df.replaceClip(1, f.copyWith(end: 120), fromStart: true)), [
        'f 600-720 t0',
      ]);
    });
  });

  group('分割：每句在時間軸上的位置不變，跟著開頭所在的那一半', () {
    test('1 倍速', () {
      final d = put(TimelineData(clips: [a, b]), [
        ('p', 100),
        ('q', 350),
        ('r', 250),
        ('b', 650),
      ]);
      final split = d.split(0, a, 300);
      expect(spans(split), spans(d));
      expect(split.texts[indexOf(split, 'p')].clip, 0);
      expect(split.texts[indexOf(split, 'r')].clip, 0);
      expect(split.texts[indexOf(split, 'q')].clip, 1);
      expect(split.texts[indexOf(split, 'b')].clip, 2);
    });

    test('手機實測的數字：145.433 秒片（8725 格）開 1.5 倍速', () {
      const long = Clip(file: '/v/rec_3.mp4', start: 0, end: 8725, speed: 150);
      final d = put(TimelineData(clips: [long, b]), [('前', 2600), ('後', 3000)]);
      expect(spans(d), ['前 2600-2780 t0', '後 3000-3180 t0']);
      final split = d.split(0, long, 4000);
      expect(spans(split), spans(d));
      expect(split.texts[indexOf(split, '後')].clip, 1);
    });
  });

  group('插在紅線（黑白、定格）：後面的字往後移插入的長度，前面的不動', () {
    late TimelineData d;
    setUp(() {
      d = put(TimelineData(clips: [a, b]), [
        ('p', 100),
        ('q', 350),
        ('r', 250),
        ('b', 650),
      ]);
    });

    test('在 A 中間插黑：A 被切開', () {
      final inserted = d.insertAt(300, Clip.black(frames: 180));
      expect(inserted.startFrame, 300);
      expect(spans(inserted.data), [
        'b 830-1010 t0',
        'p 100-280 t0',
        'q 530-710 t0',
        'r 250-430 t1',
      ]);
    });

    test('離 B 開頭不到 0.1 秒：插在 A、B 交界', () {
      final inserted = d.insertAt(602, Clip.white(frames: 180));
      expect(inserted.startFrame, 600);
      expect(spans(inserted.data), [
        'b 830-1010 t0',
        'p 100-280 t0',
        'q 350-530 t0',
        'r 250-430 t1',
      ]);
      expect(inserted.data.texts[indexOf(inserted.data, 'b')].clip, 2);
    });

    test('定格', () {
      final inserted = d.freezeAt(0, 300, frames: 180, expected: a);
      expect(spans(inserted.data), spans(d.insertAt(300, c).data));
    });

    test('加在最後：字都不動', () {
      expect(spans(d.append(c)), spans(d));
    });
  });

  group('時間軸變短，超出片尾的字', () {
    test('跨過片尾：切掉超出的部分', () {
      final d = put(TimelineData(clips: [a, b]), [('x', 590)]);
      expect(spans(d.removeClip(1, b)), ['x 590-600 t0']);
    });

    test('切完不到 6 格：刪掉', () {
      final d = put(TimelineData(clips: [a, b]), [('x', 596)]);
      expect(spans(d.removeClip(1, b)), isEmpty);
    });
  });
}
