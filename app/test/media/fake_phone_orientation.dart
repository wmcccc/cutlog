import 'dart:async';

import 'package:app/media/phone_orientation_source.dart';

/// 假的方向感應器：測試自己送角度或錯誤。
class FakePhoneOrientation implements PhoneOrientationSource {
  final _controller = StreamController<int>.broadcast();

  /// 有人在聽的次數（拿來確認有開始聽）。
  int listens = 0;

  @override
  Stream<int> degrees() {
    listens++;
    return _controller.stream;
  }

  void emit(int degrees) => _controller.add(degrees);

  void fail(Object error) => _controller.addError(error);
}
