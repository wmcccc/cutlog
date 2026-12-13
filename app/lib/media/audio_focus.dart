/// 向 Android 要「聲音焦點」：整條播放時讓別的 app 的音樂暫停。
///
/// 接續播放的兩個播放器要同時出聲（`mixWithOthers`），它們自己不會要焦點，
/// 所以由我們要（原生程式在 `AudioFocus.kt`）。
library;

import 'package:flutter/services.dart';

abstract class AudioFocus {
  /// 開始播放前叫。系統不給（例：通話中）回傳 false。
  Future<bool> request();

  /// 停止播放後叫；沒要過也可以叫。
  Future<void> release();

  /// 焦點被別人拿走（來電、別的 app 開始放音樂）時呼叫。
  set onLost(void Function()? callback);
}

class ChannelAudioFocus implements AudioFocus {
  ChannelAudioFocus() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'lost') _onLost?.call();
    });
  }

  static const _channel = MethodChannel('cutlog/audio_focus');

  void Function()? _onLost;

  @override
  set onLost(void Function()? callback) => _onLost = callback;

  @override
  Future<bool> request() async =>
      await _channel.invokeMethod<bool>('request') ?? false;

  @override
  Future<void> release() => _channel.invokeMethod<void>('release');
}
