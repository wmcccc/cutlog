import 'package:app/logic/frame_time.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('A. 秒數 ↔ 格數換算', () {
    test('1. 2 秒是第 120 格', () {
      expect(secondsToFrame(2), 120);
    });

    test('2. 2.005 秒靠近第 120 格', () {
      expect(secondsToFrame(2.005), 120);
    });

    test('3. 2.009 秒靠近第 121 格', () {
      expect(secondsToFrame(2.009), 121);
    });

    test('4. 剛好在 120.5 格時往上進位', () {
      expect(secondsToFrame(120.5 / 60), 121);
    });

    test('5. 1 小時是第 216000 格', () {
      expect(secondsToFrame(3600), 216000);
      expect(frameToSeconds(216000), 3600.0);
    });

    test('6. 第 0～216000 格，每一格換成秒數再換回來都不變', () {
      final wrong = [
        for (var frame = 0; frame <= 216000; frame++)
          if (secondsToFrame(frameToSeconds(frame)) != frame) frame,
      ];

      expect(wrong, isEmpty);
    });

    test('7. 影片 14.4 秒有 864 格', () {
      expect(videoLengthInFrames(const Duration(microseconds: 14400000)), 864);
    });

    test('8. 影片 10.2 秒有 612 格', () {
      expect(videoLengthInFrames(const Duration(microseconds: 10200000)), 612);
    });

    test('9. 影片 145.123 秒有 8707 格（往下取）', () {
      expect(
        videoLengthInFrames(const Duration(microseconds: 145123000)),
        8707,
      );
    });

    test('10. 影片 0.01 秒不到 1 格，是 0 格', () {
      expect(videoLengthInFrames(const Duration(microseconds: 10000)), 0);
    });
  });

  group('A2. 換算函式的邊界', () {
    test('37. 0 秒是第 0 格，-1 秒是第 -60 格', () {
      expect(secondsToFrame(0), 0);
      expect(secondsToFrame(-1), -60);
    });

    test('38. NaN、無限大：報錯', () {
      for (final seconds in [
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(
          () => secondsToFrame(seconds),
          throwsArgumentError,
          reason: '$seconds',
        );
      }
    });

    test('39. 格數換成秒數', () {
      expect(frameToSeconds(0), 0.0);
      expect(frameToSeconds(1), 1 / 60);
      expect(frameToSeconds(121), 121 / 60);
      expect(frameToSeconds(216000), 3600.0);
      expect(frameToSeconds(432000), 7200.0);
    });

    test('40. 影片長度在 1 格前後', () {
      expect(videoLengthInFrames(Duration.zero), 0);
      expect(videoLengthInFrames(const Duration(microseconds: 16666)), 0);
      expect(videoLengthInFrames(const Duration(microseconds: 16667)), 1);
    });

    test('41. 2 小時的影片有 432000 格', () {
      expect(videoLengthInFrames(const Duration(hours: 2)), 432000);
    });
  });
}
