/// 手機實際怎麼拿：把 Android 方向感應器的角度換成直拿、左轉、右轉、倒拿。
///
/// 拍攝頁固定直向（`docs/decisions.md` 產品第 36 題），相機套件只看畫面方向，
/// 會一直以為是直拿，所以要自己知道手機實際方向，按下錄影時告訴相機。
library;

import 'package:flutter/services.dart' show DeviceOrientation;

/// 離開目前方向要多轉幾度才換（超過 45 度再多這麼多）。
/// 手機拿在兩個方向中間（例：斜 45 度）時，不會一直換來換去。
const int orientationHysteresis = 15;

/// 每個方向在感應器角度上的中心。
/// Android `OrientationEventListener`：0 = 直拿，90 = 左邊朝上（往右轉），
/// 180 = 倒拿，270 = 右邊朝上（往左轉）。
/// 對應方式跟 CameraX 官方範例一樣（90 → `ROTATION_270` = 套件的 landscapeRight）：
/// https://developer.android.com/media/camera/camerax/orientation-rotation
const Map<DeviceOrientation, int> orientationCenters = {
  DeviceOrientation.portraitUp: 0,
  DeviceOrientation.landscapeRight: 90,
  DeviceOrientation.portraitDown: 180,
  DeviceOrientation.landscapeLeft: 270,
};

/// 感應器回報「平放、看不出方向」時的值（`ORIENTATION_UNKNOWN`）。
const int unknownDegrees = -1;

/// 把感應器角度換成方向。
///
/// - [degrees] 是 0～359，或 [unknownDegrees]（平放）；其他值是 Android 端送錯，丟例外。
/// - 平放時沿用 [previous]（跟手機內建相機一樣，平放不會轉）；還不知道就當直拿。
/// - 要離開 [previous] 超過 45 + [orientationHysteresis] 度才換方向。
DeviceOrientation orientationFromDegrees(
  int degrees, {
  DeviceOrientation? previous,
}) {
  if (degrees == unknownDegrees) {
    return previous ?? DeviceOrientation.portraitUp;
  }
  if (degrees < 0 || degrees >= 360) {
    throw ArgumentError.value(degrees, 'degrees', '方向角度要在 0～359 或 -1');
  }
  if (previous != null &&
      _distance(degrees, orientationCenters[previous]!) <=
          45 + orientationHysteresis) {
    return previous;
  }
  // 剛好在兩個方向正中間（例：45 度）時選表上前面那個
  var nearest = DeviceOrientation.portraitUp;
  var best = 360;
  for (final MapEntry(key: orientation, value: center)
      in orientationCenters.entries) {
    final d = _distance(degrees, center);
    if (d < best) {
      best = d;
      nearest = orientation;
    }
  }
  return nearest;
}

/// 圖示要轉幾圈才會是正的（正數 = 順時針）。
/// 手機往右轉（左邊朝上）時，圖示要往左轉回來，反之亦然。
double iconTurns(DeviceOrientation orientation) => switch (orientation) {
  DeviceOrientation.portraitUp => 0,
  DeviceOrientation.landscapeRight => -0.25,
  DeviceOrientation.portraitDown => 0.5,
  DeviceOrientation.landscapeLeft => 0.25,
};

/// 兩個角度在圓上差幾度（0～180）。
int _distance(int a, int b) {
  final d = (a - b).abs() % 360;
  return d > 180 ? 360 - d : d;
}
