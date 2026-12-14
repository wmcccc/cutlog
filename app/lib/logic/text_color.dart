/// 調色盤用的顏色換算（自己寫，不加套件，理由見 `docs/decisions.md`「文字」）。
library;

import 'dart:math' as math;

/// 色相 [h]（0～360）、飽和度 [s]、亮度 [v]（0～1）→ 0xRRGGBB。超出範圍丟錯。
int hsvToRgb(double h, double s, double v) {
  if (h < 0 || h > 360) throw ArgumentError.value(h, 'h', '色相要在 0～360');
  if (s < 0 || s > 1) throw ArgumentError.value(s, 's', '飽和度要在 0～1');
  if (v < 0 || v > 1) throw ArgumentError.value(v, 'v', '亮度要在 0～1');
  final c = v * s;
  final sector = (h % 360) / 60;
  final x = c * (1 - (sector % 2 - 1).abs());
  final (r, g, b) = switch (sector.floor()) {
    0 => (c, x, 0.0),
    1 => (x, c, 0.0),
    2 => (0.0, c, x),
    3 => (0.0, x, c),
    4 => (x, 0.0, c),
    _ => (c, 0.0, x),
  };
  final m = v - c;
  int channel(double value) => ((value + m) * 255).round();
  return (channel(r) << 16) | (channel(g) << 8) | channel(b);
}

/// 0xRRGGBB → 色相（0～360）、飽和度、亮度（0～1）。灰色的色相算 0。
({double h, double s, double v}) rgbToHsv(int rgb) {
  final r = ((rgb >> 16) & 0xFF) / 255;
  final g = ((rgb >> 8) & 0xFF) / 255;
  final b = (rgb & 0xFF) / 255;
  final high = math.max(r, math.max(g, b));
  final low = math.min(r, math.min(g, b));
  final delta = high - low;
  var h = 0.0;
  if (delta != 0) {
    if (high == r) {
      h = 60 * (((g - b) / delta) % 6);
    } else if (high == g) {
      h = 60 * ((b - r) / delta + 2);
    } else {
      h = 60 * ((r - g) / delta + 4);
    }
  }
  return (h: h, s: high == 0 ? 0.0 : delta / high, v: high);
}

/// 0xRRGGBB → `#RRGGBB`（大寫、補零）。
String colorHex(int rgb) =>
    '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
