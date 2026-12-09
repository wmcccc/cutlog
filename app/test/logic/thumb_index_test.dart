import 'package:app/logic/thumb_index.dart';
import 'package:flutter_test/flutter_test.dart';

Duration _ms(int ms) => Duration(milliseconds: ms);

void main() {
  group('A. 第一段要在哪些秒數抽縮圖（每 4 秒 1 張）', () {
    test('1. 14.378 秒的影片：0、4、8、12 秒', () {
      expect(coarseThumbTimes(_ms(14378)), [
        Duration.zero,
        _ms(4000),
        _ms(8000),
        _ms(12000),
      ]);
    });

    test('2. 比 4 秒短（0.5 秒）：只有 0 秒', () {
      expect(coarseThumbTimes(_ms(500)), [Duration.zero]);
    });

    test('3. 剛好 4.000 秒：只有 0 秒（4 秒已經是結尾，沒有畫面）', () {
      expect(coarseThumbTimes(_ms(4000)), [Duration.zero]);
    });

    test('4. 4.001 秒：0、4 秒', () {
      expect(coarseThumbTimes(_ms(4001)), [Duration.zero, _ms(4000)]);
    });

    test('5. 剛好 8.000 秒：0、4 秒', () {
      expect(coarseThumbTimes(_ms(8000)), [Duration.zero, _ms(4000)]);
    });

    test('6. 145 秒：37 張，最後一張在 144 秒', () {
      final times = coarseThumbTimes(_ms(145000));
      expect(times, hasLength(37));
      expect(times.last, _ms(144000));
    });

    test('7. 只有 1 微秒的影片：只有 0 秒', () {
      expect(coarseThumbTimes(const Duration(microseconds: 1)), [
        Duration.zero,
      ]);
    });

    test('8. 長度是 0 → 錯誤', () {
      expect(() => coarseThumbTimes(Duration.zero), throwsArgumentError);
    });

    test('9. 長度是負的 → 錯誤', () {
      expect(() => coarseThumbTimes(_ms(-1)), throwsArgumentError);
    });
  });

  group('B. 第一段：拖到某個位置用第幾張（從 0 開始數）', () {
    int coarse(int positionMs, {int lengthMs = 14378, int count = 4}) =>
        thumbIndex(
          position: _ms(positionMs),
          videoLength: _ms(lengthMs),
          stage: ThumbStage.coarse,
          count: count,
        );

    test('1. 0 秒 → 第 0 張', () => expect(coarse(0), 0));
    test('2. 3.999 秒 → 第 0 張（還沒到 4 秒）', () => expect(coarse(3999), 0));
    test('3. 剛好 4.000 秒 → 第 1 張', () => expect(coarse(4000), 1));
    test('4. 12.5 秒 → 第 3 張', () => expect(coarse(12500), 3));

    test('5. 最後一格（14.361 秒）→ 第 3 張', () {
      expect(coarse(14361), 3);
    });

    test('6. 剛好在結尾（14.378 秒）→ 第 3 張（播完時位置會停在這裡）', () {
      expect(coarse(14378), 3);
    });

    test('7. 實際少 1 張（只做出 3 張）：13 秒 → 第 2 張，不指到不存在的圖', () {
      expect(coarse(13000, count: 3), 2);
    });

    test('8. 實際多 1 張（做出 5 張）：結尾 → 還是第 3 張', () {
      expect(coarse(14378, count: 5), 3);
    });

    test('9. 比 4 秒短的影片（2 秒，1 張）：1.9 秒 → 第 0 張', () {
      expect(coarse(1900, lengthMs: 2000, count: 1), 0);
    });

    test('10. 剛好 8.000 秒的影片（2 張）：結尾 → 第 1 張', () {
      expect(coarse(8000, lengthMs: 8000, count: 2), 1);
    });
  });

  group('C. 第二段：拖到某個位置用第幾張（每秒 5 張）', () {
    int fine(int positionMs, {int lengthMs = 14378, int count = 72}) =>
        thumbIndex(
          position: _ms(positionMs),
          videoLength: _ms(lengthMs),
          stage: ThumbStage.fine,
          count: count,
        );

    test('1. 0 秒 → 第 0 張', () => expect(fine(0), 0));
    test('2. 0.199 秒 → 第 0 張', () => expect(fine(199), 0));
    test('3. 剛好 0.200 秒 → 第 1 張', () => expect(fine(200), 1));
    test('4. 10 秒 → 第 50 張', () => expect(fine(10000), 50));
    test('5. 結尾 14.378 秒 → 第 71 張', () => expect(fine(14378), 71));

    test('6. 實際少 1 張（71 張）：結尾 → 第 70 張', () {
      expect(fine(14378, count: 71), 70);
    });

    test('7. 實際多 1 張（73 張）：結尾 → 還是第 71 張', () {
      expect(fine(14378, count: 73), 71);
    });

    test('8. 145 秒的影片（725 張）：144.999 秒 → 第 724 張', () {
      expect(fine(144999, lengthMs: 145000, count: 725), 724);
    });

    test('9. 很短的影片（0.1 秒，1 張）：0.1 秒 → 第 0 張', () {
      expect(fine(100, lengthMs: 100, count: 1), 0);
    });
  });

  group('D. 不合理的輸入 → 錯誤（正常不會發生，但要擋）', () {
    void expectError({
      required int positionUs,
      int lengthUs = 14378000,
      int count = 4,
      ThumbStage stage = ThumbStage.coarse,
    }) {
      expect(
        () => thumbIndex(
          position: Duration(microseconds: positionUs),
          videoLength: Duration(microseconds: lengthUs),
          stage: stage,
          count: count,
        ),
        throwsArgumentError,
      );
    }

    test('1. 位置是負的（-1 微秒）', () => expectError(positionUs: -1));

    test('2. 位置超過結尾 1 微秒', () {
      expectError(positionUs: 14378001);
    });

    test('3. 張數是 0', () => expectError(positionUs: 0, count: 0));
    test('4. 張數是負的', () => expectError(positionUs: 0, count: -1));

    test('5. 影片長度是 0', () {
      expectError(positionUs: 0, lengthUs: 0);
    });

    test('6. 影片長度是負的', () {
      expectError(positionUs: 0, lengthUs: -1);
    });

    test('7. 第二段一樣會擋：位置超過結尾', () {
      expectError(positionUs: 14378001, count: 72, stage: ThumbStage.fine);
    });

    test('8. 錯誤訊息寫出收到的值', () {
      expect(
        () => thumbIndex(
          position: _ms(15000),
          videoLength: _ms(14378),
          stage: ThumbStage.fine,
          count: 72,
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.toString(),
            '訊息',
            allOf(contains('15'), contains('14.378')),
          ),
        ),
      );
    });
  });
}
