import 'dart:io';

import 'media_runner.dart';

/// 照片讀不到、或讀到的寬高不能用。
class PhotoReadException implements Exception {
  const PhotoReadException(this.message);

  /// 含檔案、完整參數、FFmpeg／ffprobe 完整輸出。
  final String message;

  @override
  String toString() => message;
}

/// 照片轉正後的寬高（短邊最多 1080，跟產品規格「照片最高當 1080p」一致）。
///
/// 不能直接用 ffprobe 量原檔：JPEG 的方向記號 ffprobe 不會套用，量到的是沒轉正的
/// 寬高（`docs/verified.md`）。所以讓 FFmpeg 轉出一張預覽圖（它會自動轉正），
/// 再量那張圖。預覽和匯出都用這個尺寸，方向才會一致。
Future<({int width, int height})> readPhotoSize(
  MediaRunner runner,
  String path,
) async {
  final dir = await Directory.systemTemp.createTemp('cutlog_photo_');
  try {
    final out = '${dir.path}/probe.jpg';
    final job = runner.startFfmpeg([
      '-n',
      '-i',
      path,
      '-frames:v',
      '1',
      '-vf',
      // 短邊縮到最多 1080，不放大；長邊照比例（偶數）
      r'scale=if(gt(iw\,ih)\,-2\,min(iw\,1080)):if(gt(iw\,ih)\,min(ih\,1080)\,-2)',
      out,
    ]);
    final made = await job.result;
    if (!made.success) {
      throw PhotoReadException(
        '讀不到照片：$path\n'
        '指令：ffmpeg ${made.arguments.join(' ')}\n輸出：\n${made.output}',
      );
    }
    final probed = await runner.runFfprobe([
      '-v',
      'error',
      '-select_streams',
      'v:0',
      '-show_entries',
      'stream=width,height',
      '-of',
      'csv=p=0',
      out,
    ]);
    final failure =
        '量不到照片大小：$path\n'
        '指令：ffprobe ${probed.arguments.join(' ')}\n輸出：\n${probed.output}';
    if (!probed.success) throw PhotoReadException(failure);
    final parts = probed.output.trim().split(',');
    final w = parts.length == 2 ? int.tryParse(parts[0]) : null;
    final h = parts.length == 2 ? int.tryParse(parts[1]) : null;
    if (w == null || h == null || w <= 0 || h <= 0) {
      throw PhotoReadException(failure);
    }
    return (width: w, height: h);
  } finally {
    await dir.delete(recursive: true);
  }
}
