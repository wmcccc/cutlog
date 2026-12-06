import 'dart:math';

import 'package:app/logic/clip.dart';
import 'package:flutter_test/flutter_test.dart';

const oneHour = 216000;

void check(int start, int end, {int videoLength = oneHour, String? file}) {
  validateClip(
    Clip(file: file ?? '/sdcard/a.mp4', start: start, end: end),
    videoLength: videoLength,
  );
}

final throwsClipException = throwsA(isA<ClipException>());

/// 必須丟出 [ClipException]，而且訊息包含每一個 [keywords]。
void expectMessage(void Function() action, List<String> keywords) {
  expect(
    action,
    throwsA(
      isA<ClipException>().having(
        (e) => e.message,
        'message',
        allOf([for (final keyword in keywords) contains(keyword)]),
      ),
    ),
  );
}

void main() {
  group('B. 剪點檢查（影片長 1 小時）', () {
    test('11. 大數字的一般情況：通過', () {
      expect(() => check(74070, 140736), returnsNormally);
    });

    test('12. 整支影片：通過', () {
      expect(() => check(0, oneHour), returnsNormally);
    });

    test('13. 開頭剛好 1 格：通過', () {
      expect(() => check(0, 1), returnsNormally);
    });

    test('14. 結尾剛好 1 格：通過', () {
      expect(() => check(oneHour - 1, oneHour), returnsNormally);
    });

    test('15. 長度 0 格：錯誤', () {
      expect(() => check(6000, 6000), throwsClipException);
    });

    test('16. 頭尾顛倒：錯誤', () {
      expect(() => check(150000, 90000), throwsClipException);
    });

    test('17. 開始是負數：錯誤', () {
      expect(() => check(-1, 500), throwsClipException);
    });

    test('18. 超過結尾 1 格：錯誤', () {
      expect(() => check(120000, oneHour + 1), throwsClipException);
    });

    test('19. 從結尾開始：錯誤', () {
      expect(() => check(oneHour, oneHour), throwsClipException);
    });

    test('20. 整段在影片外：錯誤', () {
      expect(() => check(300000, 360000), throwsClipException);
    });

    test('21. 影片長度是 0 或負數：錯誤', () {
      expect(() => check(0, 1, videoLength: 0), throwsClipException);
      expect(() => check(0, 1, videoLength: -60), throwsClipException);
    });

    test('22. 檔案路徑是空字串：錯誤', () {
      expect(() => check(0, 60, file: ''), throwsClipException);
    });

    test('23. 隨機 5000 組剪點（0～2 小時），檢查結果都正確', () {
      final random = Random(1); // 固定種子，每次測的資料都一樣
      var passed = 0;
      var rejected = 0;

      for (var i = 0; i < 5000; i++) {
        final start = random.nextInt(432001);
        final end = random.nextInt(432001);
        final isValid = start < end && end <= oneHour;

        expect(
          () => check(start, end),
          isValid ? returnsNormally : throwsClipException,
          reason: 'start=$start end=$end',
        );
        isValid ? passed++ : rejected++;
      }

      // 確認兩種情況都有測到
      expect(passed, greaterThan(100));
      expect(rejected, greaterThan(100));
    });
  });

  test('42. 錯誤訊息講清楚是哪裡錯，並附上實際數字', () {
    expectMessage(() => check(0, 60, file: ''), ['路徑是空的']);
    expectMessage(() => check(-7, 500), ['開始是負數', '-7']);
    expectMessage(() => check(900, 800), ['結尾必須大於開始', '900', '800']);
    expectMessage(() => check(0, 216001), ['超過影片長度', '216001', '216000']);
    expectMessage(() => check(0, 1, videoLength: -60), ['影片長度不正確', '-60']);
    expectMessage(() => check(0, 1, videoLength: 0), ['影片長度不正確', '0 格']);
    expectMessage(() => check(6000, 6000), ['結尾必須大於開始', '6000']);
  });

  group('B2. 路徑', () {
    test('54. 路徑只有空白：錯誤，當作空的', () {
      for (final file in [' ', '   ', '\t', '\n', ' \t\n ']) {
        expectMessage(() => check(0, 60, file: file), ['路徑是空的']);
      }
    });

    test('55. 路徑前後或中間有空白：通過（交給開檔時處理）', () {
      for (final file in [
        ' /sdcard/a.mp4',
        '/sdcard/a.mp4 ',
        '/sdcard/旅行 1.mp4',
      ]) {
        expect(() => check(0, 60, file: file), returnsNormally, reason: file);
      }
    });
  });

  group('B3. 好幾個錯誤同時發生，只報順序上的第一個', () {
    // 順序：路徑 → 影片長度 → 開始負數 → 結尾 ≤ 開始 → 結尾超過影片長度

    test('56. 路徑空 + 影片長度 0 + 開始負數：報路徑', () {
      expectMessage(() => check(-1, 999, videoLength: 0, file: ''), ['路徑是空的']);
    });

    test('57. 影片長度 0 + 開始負數 + 結尾超過：報影片長度', () {
      expectMessage(() => check(-1, 999, videoLength: 0), ['影片長度不正確']);
    });

    test('58. 開始負數 + 結尾 ≤ 開始：報開始負數', () {
      expectMessage(() => check(-5, -10), ['開始是負數']);
    });

    test('59. 開始負數 + 結尾超過：報開始負數', () {
      expectMessage(() => check(-1, 999, videoLength: 600), ['開始是負數']);
    });

    test('60. 結尾 ≤ 開始 + 結尾超過：報結尾 ≤ 開始', () {
      expectMessage(() => check(800, 700, videoLength: 600), ['結尾必須大於開始']);
    });
  });
}
