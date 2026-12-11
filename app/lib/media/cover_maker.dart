import 'dart:io';

import '../logic/clip.dart';
import '../logic/frame_time.dart';
import '../logic/stable_hash.dart';
import '../logic/video_source.dart';
import 'media_runner.dart';

/// 封面高度（像素）；寬度照比例，FFmpeg 會自動把直拍轉正。
const int coverHeight = 240;

/// 封面做不出來；[message] 是完整錯誤（含 FFmpeg 輸出）。
class CoverException implements Exception {
  const CoverException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 做好的一張封面；[warning] 是不影響結果的問題（例：舊封面刪不掉）。
class CoverResult {
  const CoverResult(this.path, {this.warning});

  final String path;
  final String? warning;
}

/// 片段列上每一格的封面：剪點開頭那一格畫面的 jpg。
///
/// 放在 `<base>/covers/`（跟拖動縮圖的資料夾分開，第 1 步換影片會清掉拖動縮圖整個資料夾）。
/// 檔名 `<影片檔名>@<開頭格數>.jpg`（相簿位置用 `uri_<雜湊>` 當影片檔名）：
/// 同一支影片、同一個開頭只做一次；
/// 先寫成 `.part.jpg`，做完才改名，被強制關掉也不會留下做一半的封面。
class CoverMaker {
  CoverMaker(this.runner, this.baseDirectory);

  final MediaRunner runner;
  final Future<String> Function() baseDirectory;

  static const _partSuffix = '.part.jpg';

  Future<String> _folder() async => '${await baseDirectory()}/covers';

  static String _base(String file) {
    // 相簿位置的最後一段可能重複（兩個來源都叫 1234），也可能有不能當檔名的字
    if (isContentUri(file)) return 'uri_${stableHash(file)}';
    final name = file.substring(file.lastIndexOf('/') + 1);
    final dot = name.lastIndexOf('.');
    return dot <= 0 ? name : name.substring(0, dot);
  }

  /// 這個剪點的封面檔名（只看影片和開頭，結尾不影響）。
  static String nameFor(Clip clip) => '${_base(clip.file)}@${clip.start}.jpg';

  /// 這個剪點的封面完整路徑。
  Future<String> pathFor(Clip clip) async =>
      '${await _folder()}/${nameFor(clip)}';

  /// 做封面；已經做好的直接回傳。開頭改了就做新的，並刪掉同一支影片舊的封面。
  Future<CoverResult> make(Clip clip) async {
    final folder = await _folder();
    final name = nameFor(clip);
    final target = '$folder/$name';
    try {
      await Directory(folder).create(recursive: true);
      if (await File(target).exists()) return CoverResult(target);
    } on FileSystemException catch (e) {
      throw CoverException('準備封面資料夾失敗：$folder\n${_describe(e)}');
    }

    final part = '$folder/${name.substring(0, name.length - 4)}$_partSuffix';
    // 不用 -y 覆蓋：FFmpeg 在 app 裡執行，-y 會一直留著，之後匯出的 -n 就衝突
    // （「both -y and -n supplied」）。上次做一半的自己先刪；一次只做一張，不會刪到別人的。
    try {
      final type = await FileSystemEntity.type(part, followLinks: false);
      if (type == FileSystemEntityType.file) {
        await File(part).delete();
      } else if (type != FileSystemEntityType.notFound) {
        throw CoverException('刪不掉上次做一半的封面：$part 不是檔案（$type）');
      }
    } on FileSystemException catch (e) {
      throw CoverException('刪不掉上次做一半的封面：$part\n${_describe(e)}');
    }
    final args = [
      '-ss',
      frameToSeconds(clip.start).toStringAsFixed(6),
      '-i',
      clip.file,
      '-frames:v',
      '1',
      '-vf',
      'scale=-2:$coverHeight',
      '-q:v',
      '4',
      part,
    ];
    final MediaResult result;
    try {
      result = await runner.startFfmpeg(args).result;
    } catch (e, stack) {
      throw CoverException('做封面時 FFmpeg 丟出例外\n影片：${clip.file}\n$e\n$stack');
    }
    if (!result.success) {
      await _deleteQuietly(part);
      throw CoverException(
        '做封面失敗（影片：${clip.file}，第 ${clip.start} 格）\n'
        'ffmpeg ${result.arguments.join(' ')}\n'
        '回傳碼：${result.returnCode}\n${result.output}',
      );
    }
    try {
      final made = File(part);
      if (!await made.exists() || await made.length() == 0) {
        throw CoverException(
          '做封面時 FFmpeg 說成功，但沒有輸出畫面（影片可能沒有這一格）\n'
          '影片：${clip.file}，第 ${clip.start} 格\n${result.output}',
        );
      }
      await made.rename(target);
    } on FileSystemException catch (e) {
      await _deleteQuietly(part);
      throw CoverException('封面改名失敗：$part → $target\n${_describe(e)}');
    }

    final warning = await _deleteOldOnes(folder, _base(clip.file), name);
    return CoverResult(target, warning: warning);
  }

  /// 刪掉同一支影片、開頭不同的舊封面。
  Future<String?> _deleteOldOnes(
    String folder,
    String base,
    String keep,
  ) async {
    final failures = <String>[];
    try {
      await for (final entry in Directory(folder).list()) {
        final name = entry.path.substring(entry.path.lastIndexOf('/') + 1);
        if (name == keep || !name.startsWith('$base@')) continue;
        if (name.endsWith(_partSuffix)) continue; // 別人正在做的
        try {
          await entry.delete();
        } on FileSystemException catch (e) {
          failures.add('刪不掉舊封面 ${entry.path}：${_describe(e)}');
        }
      }
    } on FileSystemException catch (e) {
      failures.add('列不出封面資料夾 $folder：${_describe(e)}');
    }
    return failures.isEmpty ? null : failures.join('\n');
  }

  /// 開 app 時：刪掉時間軸已經沒用到的封面，和做一半的 `.part.jpg`。回傳刪不掉的原因。
  Future<List<String>> removeUnused(Iterable<Clip> clips) async {
    final keep = {for (final clip in clips) nameFor(clip)};
    final failures = <String>[];
    try {
      final folder = Directory(await _folder());
      if (!await folder.exists()) return failures;
      await for (final entry in folder.list()) {
        final name = entry.path.substring(entry.path.lastIndexOf('/') + 1);
        if (keep.contains(name)) continue;
        try {
          await entry.delete();
        } on FileSystemException catch (e) {
          failures.add('刪不掉沒用到的封面 ${entry.path}：${_describe(e)}');
        }
      }
    } on FileSystemException catch (e) {
      failures.add('清封面資料夾失敗：${_describe(e)}');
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
