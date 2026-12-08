import 'package:app/media/video_picker.dart';

/// 照腳本回應的假相簿，並記下被叫了幾次。
class FakeVideoPicker implements VideoPicker {
  FakeVideoPicker(this.respond);

  /// 每次被叫時要回傳什麼；測試中途可以換掉。
  Future<String?> Function() respond;
  int calls = 0;

  @override
  Future<String?> pickVideo() {
    calls++;
    return respond();
  }
}
