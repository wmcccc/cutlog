/// 陰影位移：存檔記左右、上下（`TextLook.shadowX`／`shadowY`），
/// 面板上用「方向、距離」兩條滑桿，在這裡換算。
library;

import 'dart:math' as math;

import 'text_item.dart';

/// 面板滑桿的距離上限（產品規則：0～30）。
const double maxShadowDistance = 30;

/// 存檔允許左右、上下各 ±30，角落（30,30）的距離是 30√2；手改的存檔也要換算得回來，
/// 所以換算接受到這個距離，滑桿自己再限制在 [maxShadowDistance]。
final double _maxPolarDistance = maxShadowOffset * math.sqrt2;

/// 方向 [angle]（度，0 往右、90 往下、180 往左、270 往上，畫面的 y 往下）和
/// 距離 [distance]（0～30√2，滑桿只用到 30）→ 左右、上下位移（四捨五入成整數）。
({int x, int y}) shadowOffset(double angle, double distance) {
  if (angle < 0 || angle > 360) {
    throw ArgumentError.value(angle, 'angle', '方向要在 0～360 度');
  }
  if (distance < 0 || distance > _maxPolarDistance + 1e-9) {
    throw ArgumentError.value(distance, 'distance', '距離要在 0～30√2');
  }
  final rad = angle * math.pi / 180;
  return (
    x: (distance * math.cos(rad)).round(),
    y: (distance * math.sin(rad)).round(),
  );
}

/// 左右、上下位移 → 方向（0 以上、不到 360）和距離。沒有位移時方向 0、距離 0。
({double angle, double distance}) shadowPolar(int x, int y) {
  if (x == 0 && y == 0) return (angle: 0.0, distance: 0.0);
  var angle = math.atan2(y, x) * 180 / math.pi;
  if (angle < 0) angle += 360;
  if (angle >= 360) angle = 0;
  return (angle: angle, distance: math.sqrt((x * x + y * y).toDouble()));
}
