import 'package:app/logic/clip.dart';
import 'package:app/logic/text_visibility.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'text_helpers.dart';

const a = Clip(file: '/v/rec_1.mp4', start: 0, end: 600);
const base = TimelineData(clips: [a]);

void main() {
  group('哪些文字在這一格顯示', () {
    final d = put(base, [('甲', 60)]); // 60～240

    test('開始那格顯示、結束那格不顯示', () {
      expect(textsShownAt(d, 59), isEmpty);
      expect(textsShownAt(d, 60), [0]);
      expect(textsShownAt(d, 239), [0]);
      expect(textsShownAt(d, 240), isEmpty);
    });

    test('沒有文字：空', () {
      expect(textsShownAt(base, 0), isEmpty);
    });
  });

  group('疊放順序：下面那條軌畫在後面（蓋在上面）', () {
    // 甲 t0 60～240；乙 t1 100～280；丙 t2 150～330
    final d = put(base, [('甲', 60), ('乙', 100), ('丙', 150)]);

    test('三句同時：軌 0、1、2 的順序', () {
      expect(d.texts.map((t) => t.track), [0, 1, 2]);
      expect(textsShownAt(d, 200), [0, 1, 2]);
    });

    test('清單順序跟軌道順序不同時，照軌道排', () {
      final reversed = TimelineData(
        clips: d.clips,
        texts: d.texts.reversed.toList(),
      );
      final order = textsShownAt(reversed, 200);
      expect(order.map((i) => reversed.texts[i].text), ['甲', '乙', '丙']);
    });

    test('只有部分在顯示：只列顯示的', () {
      expect(textsShownAt(d, 120).map((i) => d.texts[i].text), ['甲', '乙']);
      expect(textsShownAt(d, 300).map((i) => d.texts[i].text), ['丙']);
    });

    test('同一條軌上前後相連的兩句：交界那格只有後一句', () {
      final two = put(base, [('前', 0)]);
      final next = two.addText(180, text: '後');
      expect(next.texts.map((t) => t.track), [0, 0]);
      expect(textsShownAt(next, 179).map((i) => next.texts[i].text), ['前']);
      expect(textsShownAt(next, 180).map((i) => next.texts[i].text), ['後']);
    });
  });

  group('播放中文字提早幾格', () {
    test('播放中提早 2 格（約 33 毫秒）', () {
      expect(textLeadFrame(100, playing: true, segmentEnd: 600), 102);
    });

    test('暫停或拖動時不提早', () {
      expect(textLeadFrame(100, playing: false, segmentEnd: 600), 100);
    });

    test('不跨過這一段的結尾（接縫那格不能提早出現下一段的字）', () {
      expect(textLeadFrame(599, playing: true, segmentEnd: 600), 599);
      expect(textLeadFrame(598, playing: true, segmentEnd: 600), 599);
    });
  });
}
