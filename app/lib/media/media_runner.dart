/// 一次 FFmpeg 或 ffprobe 的執行結果。
class MediaResult {
  const MediaResult({
    required this.arguments,
    required this.returnCode,
    required this.success,
    required this.output,
    this.cancelled = false,
  });

  /// 執行時用的參數（錯誤訊息要附上）。
  final List<String> arguments;
  final int? returnCode;
  final bool success;

  /// 是使用者取消，不是失敗。
  final bool cancelled;

  /// 完整輸出。
  final String output;
}

/// 一個正在跑的 FFmpeg。
class FfmpegJob {
  const FfmpegJob({required this.result, required this.cancel});

  final Future<MediaResult> result;

  /// 重複呼叫、已結束後呼叫都不會出錯。
  final Future<void> Function() cancel;
}

/// 唯一會碰 FFmpeg 套件的地方；測試時用假的代替。
abstract class MediaRunner {
  FfmpegJob startFfmpeg(List<String> arguments);

  Future<MediaResult> runFfprobe(List<String> arguments);
}
