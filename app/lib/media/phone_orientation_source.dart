/// 手機方向感應器的角度；測試時用假的代替。
library;

import 'package:flutter/services.dart';

abstract class PhoneOrientationSource {
  /// 感應器角度：0～359，平放看不出方向時是 -1。
  /// 讀不到感應器就送出錯誤（訊息要完整）。
  Stream<int> degrees();
}

/// 正式用的：Android 原生程式 `PhoneOrientationStream.kt`（`OrientationEventListener`）。
class SensorPhoneOrientation implements PhoneOrientationSource {
  const SensorPhoneOrientation();

  static const _channel = EventChannel('cutlog/phone_orientation');

  @override
  Stream<int> degrees() => _channel.receiveBroadcastStream().map(
    (value) => value is int
        ? value
        : throw StateError('Android 送來的方向不是整數：$value（${value.runtimeType}）'),
  );
}
