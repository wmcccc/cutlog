import 'package:app/logic/clip.dart';
import 'package:app/logic/trim.dart';
import 'package:flutter_test/flutter_test.dart';

Duration us(int value) => Duration(microseconds: value);
Duration ms(int value) => Duration(milliseconds: value);

void main() {
  group('整支影片當一段', () {
    test('只有 1 格的影片：開頭 0、結尾 1', () {
      final clip = fullClip('/v/a.mp4', videoLength: 1);
      expect((clip.start, clip.end), (0, 1));
    });

    test('手機實測 862 格：整支', () {
      final clip = fullClip('/v/a.mp4', videoLength: 862);
      expect((clip.file, clip.start, clip.end), ('/v/a.mp4', 0, 862));
    });

    test('影片 0 格 → 做不出整支片段', () {
      expect(
        () => fullClip('/v/a.mp4', videoLength: 0),
        throwsA(isA<ClipException>()),
      );
    });
  });

  group('播放範圍', () {
    test('格數換成時間', () {
      expect(frameToDuration(0), Duration.zero);
      expect(frameToDuration(60), ms(1000));
      expect(frameToDuration(1), us(16667));
    });
  });
}
