import 'package:image_picker/image_picker.dart';

/// 從相簿選一支影片。測試時用假的代替。
abstract class VideoPicker {
  /// 選到的影片路徑；使用者按取消就回傳 null。
  Future<String?> pickVideo();
}

/// 用 `image_picker`（1.2.4）開手機相簿。
class ImagePickerVideoPicker implements VideoPicker {
  final _picker = ImagePicker();

  @override
  Future<String?> pickVideo() async {
    final file = await _picker.pickVideo(source: ImageSource.gallery);
    return file?.path;
  }
}
