/// 手機現在實際怎麼拿（拍攝頁固定直向，畫面方向看不出來）。
/// 拍攝頁用它轉圖示；按下錄影時用它決定影片的方向。
library;

import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logic/phone_orientation.dart';
import '../media/phone_orientation_source.dart';

final phoneOrientationSourceProvider = Provider<PhoneOrientationSource>(
  (ref) => const SensorPhoneOrientation(),
);

/// 還沒收到第一筆角度時是「載入中」；讀不到感應器時是錯誤（拍攝頁會顯示）。
final phoneOrientationProvider = StreamProvider<DeviceOrientation>((
  ref,
) async* {
  DeviceOrientation? current;
  await for (final degrees
      in ref.watch(phoneOrientationSourceProvider).degrees()) {
    final next = orientationFromDegrees(degrees, previous: current);
    if (next == current) continue;
    current = next;
    yield next;
  }
});
