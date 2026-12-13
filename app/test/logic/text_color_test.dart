import 'package:app/logic/text_color.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('色相／飽和度／亮度 → 0xRRGGBB', () {
    test('邊界：純紅綠藍、白、黑、灰', () {
      expect(hsvToRgb(0, 1, 1), 0xFF0000);
      expect(hsvToRgb(120, 1, 1), 0x00FF00);
      expect(hsvToRgb(240, 1, 1), 0x0000FF);
      expect(hsvToRgb(0, 0, 1), 0xFFFFFF);
      expect(hsvToRgb(200, 0.7, 0), 0x000000);
      expect(hsvToRgb(77, 0, 0.5), 0x808080);
    });

    test('色相 360 等於 0', () {
      expect(hsvToRgb(360, 1, 1), 0xFF0000);
    });

    test('黃、青、洋紅', () {
      expect(hsvToRgb(60, 1, 1), 0xFFFF00);
      expect(hsvToRgb(180, 1, 1), 0x00FFFF);
      expect(hsvToRgb(300, 1, 1), 0xFF00FF);
    });

    test('超出範圍的值丟錯，不默默修正', () {
      expect(() => hsvToRgb(-1, 0, 0), throwsArgumentError);
      expect(() => hsvToRgb(361, 0, 0), throwsArgumentError);
      expect(() => hsvToRgb(0, 1.1, 0), throwsArgumentError);
      expect(() => hsvToRgb(0, 0, -0.1), throwsArgumentError);
    });
  });

  group('0xRRGGBB → 色相／飽和度／亮度', () {
    test('邊界', () {
      expect(rgbToHsv(0xFF0000), (h: 0.0, s: 1.0, v: 1.0));
      expect(rgbToHsv(0xFFFFFF), (h: 0.0, s: 0.0, v: 1.0));
      expect(rgbToHsv(0x000000), (h: 0.0, s: 0.0, v: 0.0));
      final blue = rgbToHsv(0x0000FF);
      expect(blue.h, 240);
    });

    test('來回換算：每一種顏色都換回原本的顏色（每 5 階取一個）', () {
      for (var r = 0; r < 256; r += 5) {
        for (var g = 0; g < 256; g += 5) {
          for (var b = 0; b < 256; b += 5) {
            final rgb = (r << 16) | (g << 8) | b;
            final hsv = rgbToHsv(rgb);
            expect(hsvToRgb(hsv.h, hsv.s, hsv.v), rgb, reason: '$rgb');
          }
        }
      }
    });
  });

  test('顏色寫成 #RRGGBB（大寫、補零）', () {
    expect(colorHex(0xFF0000), '#FF0000');
    expect(colorHex(0x00000A), '#00000A');
    expect(colorHex(0), '#000000');
  });
}
