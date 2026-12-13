import 'package:app/logic/text_shadow.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('方向（度）、距離 → 左右、上下位移', () {
    test('0 度往右、90 度往下、180 往左、270 往上（畫面的 y 往下）', () {
      expect(shadowOffset(0, 10), (x: 10, y: 0));
      expect(shadowOffset(90, 10), (x: 0, y: 10));
      expect(shadowOffset(180, 10), (x: -10, y: 0));
      expect(shadowOffset(270, 10), (x: 0, y: -10));
    });

    test('右下 45 度、距離 10：各約 7（四捨五入）', () {
      expect(shadowOffset(45, 10), (x: 7, y: 7));
    });

    test('距離 0：沒有位移', () {
      expect(shadowOffset(123, 0), (x: 0, y: 0));
    });

    test('距離最大 30：兩個方向都不超出存檔範圍 ±30', () {
      for (var a = 0; a < 360; a += 7) {
        final o = shadowOffset(a.toDouble(), 30);
        expect(o.x.abs(), lessThanOrEqualTo(30));
        expect(o.y.abs(), lessThanOrEqualTo(30));
      }
    });

    test('方向超出 0～360、距離超出 0～30√2（約 42.4）丟錯', () {
      expect(() => shadowOffset(-1, 5), throwsArgumentError);
      expect(() => shadowOffset(361, 5), throwsArgumentError);
      expect(() => shadowOffset(10, -1), throwsArgumentError);
      expect(() => shadowOffset(10, 43), throwsArgumentError);
    });
  });

  group('左右、上下位移 → 方向、距離', () {
    test('四個方向', () {
      expect(shadowPolar(5, 0), (angle: 0.0, distance: 5.0));
      expect(shadowPolar(0, 5), (angle: 90.0, distance: 5.0));
      expect(shadowPolar(-5, 0), (angle: 180.0, distance: 5.0));
      expect(shadowPolar(0, -5), (angle: 270.0, distance: 5.0));
    });

    test('沒有位移：方向 0、距離 0', () {
      expect(shadowPolar(0, 0), (angle: 0.0, distance: 0.0));
    });

    test('方向永遠在 0～360 之間（不含 360）', () {
      for (var x = -30; x <= 30; x += 3) {
        for (var y = -30; y <= 30; y += 3) {
          final p = shadowPolar(x, y);
          expect(p.angle, inInclusiveRange(0, 359.999));
        }
      }
    });

    test('存檔的位移 → 方向距離 → 位移：每一組 ±30 都換回一模一樣', () {
      for (var x = -30; x <= 30; x++) {
        for (var y = -30; y <= 30; y++) {
          final p = shadowPolar(x, y);
          expect(shadowOffset(p.angle, p.distance), (x: x, y: y));
        }
      }
    });

    test('方向距離 → 位移：跟精確值差不超過 0.5（四捨五入）', () {
      final o = shadowOffset(30, 20);
      expect((o.x - 17.3205).abs(), lessThanOrEqualTo(0.5));
      expect((o.y - 10).abs(), lessThanOrEqualTo(0.5));
    });
  });
}
