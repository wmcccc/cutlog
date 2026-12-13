import 'package:app/logic/clip.dart';
import 'package:app/logic/sequence.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 長度 180、1（只有 1 格）、120 格
  final sequence = Sequence(const [
    Clip(file: '/a.mp4', start: 70, end: 250),
    Clip(file: '/b.mp4', start: 5, end: 6),
    Clip(file: '/a.mp4', start: 0, end: 120),
  ]);

  void expectAt(int frame, int index, int sourceFrame) {
    final at = sequence.locate(frame);
    expect((at.index, at.sourceFrame), (index, sourceFrame), reason: '$frame');
  }

  test('總長是每段剪後長度相加', () {
    expect(sequence.totalFrames, 301);
    expect([for (var i = 0; i < 3; i++) sequence.startOf(i)], [0, 180, 181]);
  });

  test('整條的第幾格換成第幾段、原片第幾格；剛好在接縫算下一段', () {
    expectAt(0, 0, 70);
    expectAt(179, 0, 249);
    expectAt(180, 1, 5);
    expectAt(181, 2, 0);
    expectAt(300, 2, 119);
  });

  test('超出範圍：前面算第一格，後面停在最後一段的結尾', () {
    expectAt(-5, 0, 70);
    expectAt(301, 2, 120);
    expectAt(9999, 2, 120);
  });

  test('原片格數換回整條位置，超出剪點的部分算在剪點上', () {
    expect(sequence.globalOf(0, 70), 0);
    expect(sequence.globalOf(2, 30), 211);
    expect(sequence.globalOf(0, 0), 0);
    expect(sequence.globalOf(0, 999), 180);
  });

  test('空時間軸：總長 0，不能查位置', () {
    final empty = Sequence(const []);
    expect(empty.totalFrames, 0);
    expect(() => empty.locate(0), throwsStateError);
  });
}
