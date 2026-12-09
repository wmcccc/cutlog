import 'package:app/logic/phone_orientation.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:flutter_test/flutter_test.dart';

const up = DeviceOrientation.portraitUp;
const down = DeviceOrientation.portraitDown;
const left = DeviceOrientation.landscapeLeft;
const right = DeviceOrientation.landscapeRight;

void main() {
  group('還不知道方向時，取最近的', () {
    for (final (degrees, expected) in [
      (0, up),
      (10, up),
      (350, up),
      (359, up),
      (44, up),
      (46, right),
      (90, right),
      (134, right),
      (136, down),
      (180, down),
      (224, down),
      (226, left),
      (270, left),
      (314, left),
      (316, up),
    ]) {
      test('$degrees 度 → ${expected.name}', () {
        expect(orientationFromDegrees(degrees), expected);
      });
    }

    test('剛好在兩個方向正中間：選表上前面那個（直拿、右轉、倒拿、左轉）', () {
      expect(orientationFromDegrees(45), up);
      expect(orientationFromDegrees(135), right);
      expect(orientationFromDegrees(225), down);
      expect(orientationFromDegrees(315), up);
    });
  });

  group('已經有方向時，要多轉一點才換（不會在中間抖）', () {
    test('直拿轉到 50 度還是直拿', () {
      expect(orientationFromDegrees(50, previous: up), up);
    });

    test('直拿轉到剛好 60 度還是直拿，61 度才換成右轉', () {
      expect(orientationFromDegrees(60, previous: up), up);
      expect(orientationFromDegrees(61, previous: up), right);
    });

    test('往左轉也一樣：300 度還是直拿，299 度換成左轉', () {
      expect(orientationFromDegrees(300, previous: up), up);
      expect(orientationFromDegrees(299, previous: up), left);
    });

    test('右轉回直拿：30 度（離右轉 60 度）還是右轉，29 度才換回直拿', () {
      expect(orientationFromDegrees(30, previous: right), right);
      expect(orientationFromDegrees(29, previous: right), up);
    });

    test('左轉時跨過 0 度算距離（10 度離 270 度是 100 度）', () {
      expect(orientationFromDegrees(10, previous: left), up);
      expect(orientationFromDegrees(330, previous: left), left);
      expect(orientationFromDegrees(331, previous: left), up);
    });

    test('一下子轉很多（直拿直接到倒拿）就換成倒拿', () {
      expect(orientationFromDegrees(180, previous: up), down);
    });

    test('在原本方向附近就不換', () {
      for (final o in orientationCenters.keys) {
        expect(orientationFromDegrees(orientationCenters[o]!, previous: o), o);
      }
    });
  });

  group('平放（看不出方向）', () {
    test('沿用原本方向', () {
      expect(orientationFromDegrees(unknownDegrees, previous: left), left);
      expect(orientationFromDegrees(unknownDegrees, previous: down), down);
    });

    test('一開始就平放：當直拿', () {
      expect(orientationFromDegrees(unknownDegrees), up);
    });
  });

  group('Android 端送錯的角度：丟例外，不默默當直拿', () {
    for (final degrees in [360, 361, -2, -90, 720]) {
      test('$degrees', () {
        expect(
          () => orientationFromDegrees(degrees, previous: up),
          throwsArgumentError,
        );
      });
    }
  });

  group('圖示轉多少', () {
    test('直拿不轉、倒拿轉半圈', () {
      expect(iconTurns(up), 0);
      expect(iconTurns(down), 0.5);
    });

    test('手機往右轉（左邊朝上），圖示往左轉四分之一圈', () {
      expect(iconTurns(right), -0.25);
    });

    test('手機往左轉（右邊朝上），圖示往右轉四分之一圈', () {
      expect(iconTurns(left), 0.25);
    });
  });
}
