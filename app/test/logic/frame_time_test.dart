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

  group('A3. 太大或是負的', () {
    Matcher argumentError(String keyword) => throwsA(
      isA<ArgumentError>().having(
        (e) => e.message,
        'message',
        contains(keyword),
      ),
    );

    test('49. 秒數大到換算後存不下：報錯', () {
      for (final seconds in [
        1e20,
        -1e20,
        double.maxFinite,
        -double.maxFinite,
        // 2^58 秒 = 約 1.7 × 10^19 格，剛好超過能存的上限（約 9.2 × 10^18）
        288230376151711744.0,
      ]) {
        expect(
          () => secondsToFrame(seconds),
          argumentError('太大'),
          reason: '$seconds',
        );
      }
    });

    test('50. 很大但存得下的秒數照常換算', () {
      expect(secondsToFrame(1e15), 60000000000000000);
      // 2^57 秒 = 8646911284551352320 格，還在上限內
      expect(secondsToFrame(144115188075855872.0), 8646911284551352320);
    });

    test('51. 負數剛好在兩格中間：取離 0 比較遠的那一格', () {
      expect(secondsToFrame(-120.5 / 60), -121);
    });

    test('52. 影片長度是負的：報錯', () {
      for (final duration in const [
        Duration(microseconds: -1),
        Duration(microseconds: -10000),
        Duration(seconds: -1),
      ]) {
        expect(
          () => videoLengthInFrames(duration),
          argumentError('負的'),
          reason: '$duration',
        );
      }
    });

    test('53. 影片長到換算時存不下：報錯', () {
      // 153722867280912930 微秒 × 60 剛好還存得下；再多 1 微秒就超過
      expect(
        videoLengthInFrames(const Duration(microseconds: 153722867280912930)),
        9223372036854,
      );
      expect(
        () => videoLengthInFrames(
          const Duration(microseconds: 153722867280912931),
        ),
        argumentError('太長'),
      );
    });
  });
}
