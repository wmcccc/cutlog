import 'package:app/logic/clip.dart';
import 'package:app/logic/trim.dart';
import 'package:flutter_test/flutter_test.dart';

// 手機實測的橫拍影片：14.378 秒 → 862 格
const length = 862;
const full = Clip(file: '/v/a.mp4', start: 0, end: length);

Duration us(int value) => Duration(microseconds: value);
Duration ms(int value) => Duration(milliseconds: value);

TrimResult start(Duration at, {Clip clip = full, int videoLength = length}) =>
    setTrimStart(clip, at, videoLength: videoLength);

TrimResult end(Duration at, {Clip clip = full, int videoLength = length}) =>
    setTrimEnd(clip, at, videoLength: videoLength);

void expectClip(TrimResult r, int s, int e, {bool aligned = false}) {
  expect(r, isA<TrimChanged>());
  r as TrimChanged;
  expect((r.clip.start, r.clip.end), (s, e));
  expect(r.clip.file, full.file);
  expect(r.alignedToVideoEnd, aligned);
}

void expectRejected(TrimResult r, String keyword) {
  expect(
    r,
    isA<TrimRejected>().having((x) => x.message, 'message', contains(keyword)),
  );
}

void main() {
  group('設開頭', () {
    test('位置 0 → 開頭 0', () => expectClip(start(Duration.zero), 0, length));

    test('2 秒 → 第 120 格', () => expectClip(start(ms(2000)), 120, length));

    test('兩格中間取遠離 0 的那格（0.025 秒 = 1.5 格 → 2）', () {
      expectClip(start(us(25000)), 2, length);
    });

    test('不到半格（0.0083 秒）→ 第 0 格', () {
      expectClip(start(us(8300)), 0, length);
    });

    test('剛好比結尾少 1 格 → 可以（最短 1 格）', () {
      const clip = Clip(file: '/v/a.mp4', start: 0, end: 120);
      expectClip(start(us(1983333), clip: clip), 119, 120);
    });

    test('跟結尾同一格 → 拒絕，不對調', () {
      const clip = Clip(file: '/v/a.mp4', start: 0, end: 120);
      expectRejected(start(ms(2000), clip: clip), '開頭要在結尾之前');
    });

    test('在結尾之後 → 拒絕', () {
      const clip = Clip(file: '/v/a.mp4', start: 0, end: 120);
      expectRejected(start(ms(5000), clip: clip), '開頭要在結尾之前');
    });

    test('在影片最後（超過格數）→ 拒絕', () {
      expectRejected(start(ms(14400)), '開頭要在結尾之前');
    });
  });

  group('設結尾', () {
    test('10 秒 → 第 600 格', () => expectClip(end(ms(10000)), 0, 600));

    test('剛好最後一格，沒有對齊提示', () {
      // 862 格 = 14.366666… 秒
      expectClip(end(us(14366667)), 0, length);
    });

    test('超過影片（播放器 14.400 秒）→ 對齊最後一格並提示', () {
      expectClip(end(ms(14400)), 0, length, aligned: true);
    });

    test('四捨五入後超過 1 格也算對齊（14.378 秒 → 863 → 862）', () {
      expectClip(end(ms(14378)), 0, length, aligned: true);
    });

    test('比開頭多 1 格 → 可以', () {
      const clip = Clip(file: '/v/a.mp4', start: 120, end: length);
      expectClip(end(us(2016667), clip: clip), 120, 121);
    });

    test('跟開頭同一格 → 拒絕', () {
      const clip = Clip(file: '/v/a.mp4', start: 120, end: length);
      expectRejected(end(ms(2000), clip: clip), '開頭要在結尾之前');
    });

    test('在開頭之前 → 拒絕', () {
      const clip = Clip(file: '/v/a.mp4', start: 120, end: length);
      expectRejected(end(ms(1000), clip: clip), '開頭要在結尾之前');
    });

    test('位置 0 → 拒絕', () {
      expectRejected(end(Duration.zero), '開頭要在結尾之前');
    });
  });

  group('只有 1 格的影片', () {
    const one = Clip(file: '/v/a.mp4', start: 0, end: 1);

    test('整支就是開頭 0、結尾 1', () {
      final clip = fullClip('/v/a.mp4', videoLength: 1);
      expect((clip.start, clip.end), (0, 1));
    });

    test('在結尾按「設為結尾」→ 還是 1', () {
      expectClip(end(ms(20), clip: one, videoLength: 1), 0, 1);
    });
  });

  group('不該發生的輸入', () {
    test('位置是負的 → 丟錯', () {
      expect(() => start(us(-1)), throwsArgumentError);
      expect(() => end(us(-1)), throwsArgumentError);
    });

    test('影片 0 格 → 做不出整支片段', () {
      expect(
        () => fullClip('/v/a.mp4', videoLength: 0),
        throwsA(isA<ClipException>()),
      );
    });

    test('原本的剪點就不合理（結尾超過長度）→ 丟錯，不偷偷修', () {
      const bad = Clip(file: '/v/a.mp4', start: 0, end: 9999);
      expect(() => start(ms(1000), clip: bad), throwsA(isA<ClipException>()));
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
