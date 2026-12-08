import 'package:image_picker/image_picker.dart';

import 'content_videos.dart';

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

/// 實驗 R3 方法 3：自己寫的原生選片，拿到的是相簿原檔的位置，不是複本。
class ContentUriVideoPicker implements VideoPicker {
  const ContentUriVideoPicker([this.videos = const ContentVideos()]);

  final ContentVideos videos;

  @override
  Future<String?> pickVideo() => videos.pick();
}
