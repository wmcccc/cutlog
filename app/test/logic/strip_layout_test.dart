import 'package:app/logic/clip.dart';
import 'package:app/logic/strip_layout.dart';
import 'package:flutter_test/flutter_test.dart';

Clip c(int frames) => Clip(file: '/a.mp4', start: 100, end: 100 + frames);

void main() {
  test('寬度照剪後長度（1 格 1 點），太短的撐到最小寬度', () {
    final layout = StripLayout([c(180), c(1), c(24), c(25)]);
    expect([for (var i = 0; i < 4; i++) layout.widthOf(i)], [180, 24, 24, 25]);
    expect([for (var i = 0; i < 4; i++) layout.startOf(i)], [0, 180, 204, 228]);
    expect(layout.width, 253);
  });

  test('格數 ↔ 位置：每一格換過去再換回來都一樣', () {
    final layout = StripLayout([c(180), c(1), c(7), c(600), c(23)]);
    for (var frame = 0; frame <= 811; frame++) {
      expect(layout.frameAt(layout.offsetOf(frame)), frame, reason: '$frame');
    }
  });

  test('接縫上的位置算下一段的開頭', () {
    final layout = StripLayout([c(180), c(60)]);
    expect(layout.offsetOf(180), 180);
    expect(layout.frameAt(180), 180);
  });

  test('位置超出兩端：夾在 0 到總長', () {
    final layout = StripLayout([c(180), c(1)]);
    expect(layout.frameAt(-30), 0);
    expect(layout.frameAt(9999), 181);
    expect(layout.offsetOf(-5), 0);
    expect(layout.offsetOf(9999), 204);
  });

  test('撐寬的短片段：位置按比例分給它的格子', () {
    final layout = StripLayout([c(2)]);
    expect(layout.frameAt(0), 0);
    expect(layout.frameAt(12), 1);
    expect(layout.frameAt(24), 2);
  });

  test('沒有片段、剪點不合理的段不會讓它壞掉', () {
    expect(StripLayout(const []).width, 0);
    expect(StripLayout(const []).frameAt(10), 0);
    expect(StripLayout(const []).offsetOf(10), 0);
    final bad = StripLayout([c(60), c(0), c(-30), c(60)]);
    expect(bad.widthOf(1), 24);
    expect(bad.widthOf(2), 24);
    expect(bad.frameAt(bad.startOf(3) + 10), 70);
    expect(bad.frameAt(bad.startOf(1) + 5), 60);
  });
}
