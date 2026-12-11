import '../logic/video_source.dart';
import 'content_videos.dart';

/// 從相簿選一支影片。測試時用假的代替。
abstract class VideoPicker {
  /// 選到的影片位置；使用者按取消就回傳 null。
  Future<String?> pickVideo();
}

/// 用自己寫的原生選片（`ContentVideos.kt`），拿到相簿原檔的位置，不複製影片。
class ContentUriVideoPicker implements VideoPicker {
  const ContentUriVideoPicker([this.videos = const ContentVideos()]);

  final ContentVideos videos;

  @override
  Future<String?> pickVideo() async {
    final source = await videos.pick();
    if (source != null && !isContentUri(source)) {
      throw StateError('選片回傳的不是相簿位置：「$source」');
    }
    return source;
  }
}
