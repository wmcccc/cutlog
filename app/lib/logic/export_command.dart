import 'clip.dart';
import 'frame_time.dart';
import 'video_source.dart';

/// 用哪種編碼器：硬體（h264_mediacodec）或軟體（x264）。
enum Encoder { hardware, software }

/// 把一個片段變成 FFmpeg 匯出指令的參數（只產生參數，不執行）。
///
/// 每個選項都是獨立的一項，路徑有空格或引號也不會出錯。
/// 剪點不合理時丟出 [ClipException]；路徑或位元率有問題時丟出 [ArgumentError]。
/// [encoder] 預設是硬體編碼；x264 不用位元率，但位元率仍要大於 0（兩條路規則一致）。
/// 好幾個錯誤同時發生時，只報第一個，順序：片段 → 輸入路徑 → 輸出路徑 → 位元率。
List<String> buildExportArguments(
  Clip clip, {
  required int videoLength,
  required int bitrate,
  required String outputPath,
  Encoder encoder = Encoder.hardware,
}) {
  validateClip(clip, videoLength: videoLength);
  _checkInputPath(clip.file);
  _checkOutputPath(outputPath, input: clip.file);
  if (bitrate <= 0) {
    throw ArgumentError('位元率必須大於 0：$bitrate');
  }

  return [
    '-n', // 輸出檔已存在時由 ffmpeg 拒絕，不覆蓋
    '-ss', _seconds(clip.start),
    '-t', _seconds(clip.end - clip.start), // 用格數相減再換算，避免四捨五入的誤差
    '-i', clip.file,
    ..._videoOptions(encoder, bitrate),
    '-c:a', 'aac',
    '-b:a', '192k',
    outputPath,
  ];
}

/// 影像編碼的參數。x264 用 crf 控制畫質，不用位元率。
List<String> _videoOptions(Encoder encoder, int bitrate) {
  switch (encoder) {
    case Encoder.hardware:
      return [
        '-c:v',
        'h264_mediacodec',
        '-b:v',
        '$bitrate',
        '-pix_fmt',
        'yuv420p',
      ];
    case Encoder.software:
      return [
        '-c:v', 'libx264', '-preset', 'medium', '-crf', '18', //
        '-pix_fmt', 'yuv420p',
      ];
  }
}

/// 格數換成秒數文字，固定 6 位小數（不會出現 1e10 這種寫法）。
String _seconds(int frames) => frameToSeconds(frames).toStringAsFixed(6);

/// 輸入可以是檔案路徑或相簿位置；輸出只能是檔案路徑。
void _checkInputPath(String path) {
  if (!path.startsWith('/') && !isContentUri(path)) {
    throw ArgumentError('輸入路徑必須是絕對路徑（以 / 開頭）：$path');
  }
  if (path.contains('\u0000')) {
    throw ArgumentError('輸入路徑含有空字元，不能使用');
  }
}

void _checkOutputPath(String path, {required String input}) {
  if (path.trim().isEmpty) {
    throw ArgumentError('輸出路徑是空的');
  }
  if (!path.startsWith('/')) {
    throw ArgumentError('輸出路徑必須是絕對路徑（以 / 開頭）：$path');
  }
  if (path.contains('\u0000')) {
    throw ArgumentError('輸出路徑含有空字元，不能使用');
  }
  // 只收小寫：存相簿那邊只認小寫 .mp4，大寫匯出了也存不進相簿
  if (!path.endsWith('.mp4')) {
    throw ArgumentError('輸出檔必須是 .mp4（副檔名只能小寫）：$path');
  }
  if (path == input) {
    throw ArgumentError('輸出不能跟原片是同一個檔案：$path');
  }
}
