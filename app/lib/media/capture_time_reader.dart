/// 讀一段片段的拍攝時間：影片用 ffprobe、照片用 EXIF（原生讀）。
/// 規則（開始還是錄完、時區）見 `capture_time.dart`。
library;

import '../logic/capture_time.dart';
import '../logic/clip.dart';
import '../logic/clip_kind.dart';
import 'content_videos.dart';
import 'media_runner.dart';
import 'video_info.dart';

class CaptureTimeReader {
  CaptureTimeReader({
    required this.runner,
    required this.content,
    this.zone = phoneZoneOffset,
  });

  final MediaRunner runner;
  final ContentVideos content;
  final ZoneOffset zone;

  /// 讀 [clip] 那支檔案的拍攝時間。讀的過程出錯回傳 [CaptureError]
  /// （訊息有檔案和完整原因）；檔案本來就沒記回傳 [CaptureNone]。
  /// 黑白畫面沒有檔案，不該來問，丟 [StateError]。
  Future<CaptureInfo> read(Clip clip) async {
    if (clip.isSolid) throw StateError('黑白畫面沒有檔案，不能讀拍攝時間');
    final file = clip.file;
    try {
      if (clip.type == ClipType.photo) {
        final exif = await content.exifTime(file);
        return photoCaptureInfo(
          dateTime: exif.dateTime,
          offset: exif.offset,
          zone: zone,
        );
      }
      final kind = clipKindOf(file);
      if (kind == ClipKind.unknown) {
        return CaptureError(
          '認不得這支影片是怎麼來的（不是 app 錄的、也不是相簿匯入的），'
          '不知道檔案記的是開始還是錄完的時間\n檔案：$file',
        );
      }
      final info = await readVideoInfo(runner, file);
      return videoCaptureInfo(
        creationTime: info.creationTime,
        videoSeconds: info.videoSeconds,
        // app 自己錄的記開始時間；相簿匯入的相機影片記錄完的時間
        isEndTime: kind == ClipKind.imported,
        zone: zone,
      );
    } on MediaProbeException catch (e) {
      return CaptureError('讀拍攝時間失敗\n${e.message}');
    } catch (e, stack) {
      return CaptureError('讀拍攝時間失敗\n檔案：$file\n$e\n$stack');
    }
  }
}
