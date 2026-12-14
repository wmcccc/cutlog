import 'dart:io';

import '../logic/stable_hash.dart';
import 'media_runner.dart';
import 'video_info.dart';

/// 預覽小檔做不出來；[message] 是完整錯誤（含 GIF、指令、FFmpeg 輸出）。
class GifPreviewException implements Exception {
  const GifPreviewException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// GIF 的預覽小檔：匯入時用 FFmpeg 轉成 mp4 放 app 資料夾，預覽播它，匯出讀 GIF 原檔
/// （決定見 `docs/decisions.md`「GIF 預覽」）。
///
/// 做法在手機上量過（`docs/verified.md`）：
/// - 轉成每秒 60 格：長度和每格出現的時間都跟 GIF 一致（每格停留時間不同的也對）。
/// - 寬高要湊成偶數：321×241 直接轉 H.264 會失敗。
/// - 透明處要先疊在黑底上：不處理會變白色。
///
/// 放在 `<base>/gif_previews/gif_<雜湊>.mp4`（不放 cache，系統不會自己清）。
/// 先寫成 `.part.mp4`、量過長度才改名，被強制關掉也不會留下做一半的檔。
class GifPreviewMaker {
  GifPreviewMaker(
    this.runner,
    this.baseDirectory, {
    this.folder = 'gif_previews',
  });

  final MediaRunner runner;
  final Future<String> Function() baseDirectory;
  final String folder;

  static const _partSuffix = '.part.mp4';

  /// 預覽小檔跟 GIF 原檔的長度最多差幾格。
  static const _allowedFrameDifference = 1;

  /// 這個 GIF（相簿位置）的預覽小檔檔名；同一個位置每次一樣。
  static String nameFor(String source) => 'gif_${stableHash(source)}.mp4';

  Future<String> _folder() async => '${await baseDirectory()}/$folder';

  /// 做預覽小檔；已經做好的直接回傳路徑。[info] 是 GIF 原檔讀出來的資訊。
  Future<String> make(String source, VideoInfo info) async {
    final folder = await _folder();
    final name = nameFor(source);
    final target = '$folder/$name';
    try {
      await Directory(folder).create(recursive: true);
      if (await File(target).exists()) return target;
    } on FileSystemException catch (e) {
      throw GifPreviewException('準備 GIF 預覽資料夾失敗：$folder\n${_describe(e)}');
    }

    final part = '$folder/${name.substring(0, name.length - 4)}$_partSuffix';
    // 不用 -y 覆蓋：FFmpeg 在 app 裡執行，-y 會一直留著，之後匯出的 -n 就衝突
    try {
      final type = await FileSystemEntity.type(part, followLinks: false);
      if (type == FileSystemEntityType.file) {
        await File(part).delete();
      } else if (type != FileSystemEntityType.notFound) {
        throw GifPreviewException('刪不掉上次做一半的預覽小檔：$part 不是檔案（$type）');
      }
    } on FileSystemException catch (e) {
      throw GifPreviewException('刪不掉上次做一半的預覽小檔：$part\n${_describe(e)}');
    }

    final args = _arguments(source, info, part);
    final MediaResult result;
    try {
      result = await runner.startFfmpeg(args).result;
    } catch (e, stack) {
      await _deleteQuietly(part);
      throw GifPreviewException(
        '做 GIF 預覽小檔時 FFmpeg 丟出例外\nGIF：$source\n$e\n$stack',
      );
    }
    if (!result.success) {
      await _deleteQuietly(part);
      throw GifPreviewException(
        '做 GIF 預覽小檔失敗\nGIF：$source\n'
        'ffmpeg ${result.arguments.join(' ')}\n'
        '回傳碼：${result.returnCode}\n${result.output}',
      );
    }

    try {
      final made = File(part);
      if (!await made.exists() || await made.length() == 0) {
        throw GifPreviewException(
          '做 GIF 預覽小檔時 FFmpeg 說成功，但沒有輸出\nGIF：$source\n${result.output}',
        );
      }
      await _checkLength(source, info, part);
      await made.rename(target);
    } on GifPreviewException {
      await _deleteQuietly(part);
      rethrow;
    } on FileSystemException catch (e) {
      await _deleteQuietly(part);
      throw GifPreviewException('預覽小檔改名失敗：$part → $target\n${_describe(e)}');
    }
    return target;
  }

  /// 預覽和匯出要用同一份時間：小檔長度跟 GIF 差太多就報錯，不讓它默默不一致。
  Future<void> _checkLength(String source, VideoInfo info, String part) async {
    final VideoInfo made;
    try {
      made = await readVideoInfo(runner, part);
    } on MediaProbeException catch (e) {
      throw GifPreviewException('讀不出轉好的預覽小檔\nGIF：$source\n${e.message}');
    }
    final difference = (made.lengthInFrames - info.lengthInFrames).abs();
    if (difference > _allowedFrameDifference) {
      throw GifPreviewException(
        '預覽小檔的長度跟 GIF 對不上：小檔 ${made.lengthInFrames} 格，'
        'GIF ${info.lengthInFrames} 格（最多差 $_allowedFrameDifference 格）\n'
        'GIF：$source',
      );
    }
  }

  List<String> _arguments(String source, VideoInfo info, String output) {
    final width = _even(info.displayWidth);
    final height = _even(info.displayHeight);
    final graph =
        'color=c=black:s=${width}x$height:r=60[bg];'
        '[0:v]fps=60,scale=trunc(iw/2)*2:trunc(ih/2)*2,format=rgba[fg];'
        '[bg][fg]overlay=shortest=1,format=yuv420p[v]';
    return [
      '-i',
      source,
      '-filter_complex',
      graph,
      '-map',
      '[v]',
      '-an',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '18',
      '-pix_fmt',
      'yuv420p',
      '-movflags',
      '+faststart',
      output,
    ];
  }

  static int _even(int value) => value < 2 ? 2 : value - value % 2;

  /// 做好的預覽小檔（不含 `.part`）。
  Future<List<String>> list() async {
    final directory = Directory(await _folder());
    if (!await directory.exists()) return [];
    final paths = <String>[];
    await for (final entry in directory.list()) {
      if (entry is File &&
          entry.path.endsWith('.mp4') &&
          !entry.path.endsWith(_partSuffix)) {
        paths.add(entry.path);
      }
    }
    return paths..sort();
  }

  /// 開 app 時：刪掉時間軸（含復原紀錄）已經沒用到的預覽小檔，和做一半的 `.part.mp4`。
  /// 回傳刪不掉的原因。
  Future<List<String>> removeUnused(Iterable<String> sources) async {
    final keep = {for (final source in sources) nameFor(source)};
    final failures = <String>[];
    try {
      final directory = Directory(await _folder());
      if (!await directory.exists()) return failures;
      await for (final entry in directory.list()) {
        final name = entry.path.substring(entry.path.lastIndexOf('/') + 1);
        if (keep.contains(name)) continue;
        try {
          await entry.delete();
        } on FileSystemException catch (e) {
          failures.add('刪不掉沒用到的 GIF 預覽小檔 ${entry.path}：${_describe(e)}');
        }
      }
    } on FileSystemException catch (e) {
      failures.add('清 GIF 預覽資料夾失敗：${_describe(e)}');
    }
    return failures;
  }

  Future<void> _deleteQuietly(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // 做一半的檔下次開 app 會清掉（removeUnused）
    }
  }

  static String _describe(FileSystemException e) =>
      '${e.message}${e.osError == null ? '' : '（${e.osError}）'}';
}
