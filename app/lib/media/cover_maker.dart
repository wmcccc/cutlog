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

/// 做好的一張封面。
class CoverResult {
  const CoverResult(this.path);

  final String path;
}

/// 片段列上每一格的封面：剪點開頭那一格畫面的 jpg。
///
/// 放在 `<base>/covers/`（跟拖動縮圖的資料夾分開，第 1 步換影片會清掉拖動縮圖整個資料夾）。
/// 檔名 `<影片檔名>@<開頭格數>.jpg`（相簿位置用 `uri_<雜湊>` 當影片檔名）：
/// 同一支影片、同一個開頭只做一次；
/// 先寫成 `.part.jpg`，做完才改名，被強制關掉也不會留下做一半的封面。
class CoverMaker {
  CoverMaker(
    this.runner,
    this.baseDirectory, {
    this.folder = 'covers',
    this.scale = 'scale=-2:$coverHeight',
    this.inputFor = _same,
  });

  final MediaRunner runner;
  final Future<String> Function() baseDirectory;

  /// 實際讀哪個檔（預設就是原檔）。GIF 讀轉好的預覽小檔：透明處是黑的，跟預覽、匯出一致。
  /// 封面檔名仍用原檔算。
  final String Function(String file) inputFor;

  static String _same(String file) => file;

  /// 放在 `<base>/` 底下哪個資料夾（預覽大圖另外放，才不會被當成封面清掉）。
  final String folder;

  /// FFmpeg 的 `-vf` 縮放；預設封面高 [coverHeight]。
  final String scale;

  /// 預覽大圖：方向轉正、短邊最多 1080、不放大（跟匯出看到的一樣）。
  static const previewScale =
      r'scale=if(gt(iw\,ih)\,-2\,min(iw\,1080)):if(gt(iw\,ih)\,min(ih\,1080)\,-2)';

  static const _partSuffix = '.part.jpg';

  Future<String> _folder() async => '${await baseDirectory()}/$folder';

  static String _base(String file) {
    // 相簿位置的最後一段可能重複（兩個來源都叫 1234），也可能有不能當檔名的字
    if (isContentUri(file)) return 'uri_${stableHash(file)}';
    final name = file.substring(file.lastIndexOf('/') + 1);
    final dot = name.lastIndexOf('.');
    return dot <= 0 ? name : name.substring(0, dot);
  }

  /// 封面要的是原檔的第幾格：影片是剪點開頭，定格是停的那格，照片是第 0 格。
  static int _frameOf(Clip clip) => switch (clip.type) {
    ClipType.freeze => clip.freezeAt,
    ClipType.photo => 0,
    _ => clip.start,
  };

  /// 這個剪點的封面檔名（只看原檔和那一格，結尾不影響）。黑白沒有封面，回傳空字串。
  static String nameFor(Clip clip) =>
      clip.isSolid ? '' : '${_base(clip.file)}@${_frameOf(clip)}.jpg';

  /// 這個剪點的封面完整路徑。
  Future<String> pathFor(Clip clip) async =>
      '${await _folder()}/${nameFor(clip)}';

  /// 做封面；已經做好的直接回傳。
  /// 舊封面不在這裡刪：分割後別段、或復原會用到，開 app 時 [removeUnused] 才清。
  Future<CoverResult> make(Clip clip) async {
    if (clip.isSolid) {
      throw ArgumentError('黑白素材沒有封面（畫面是純色，直接畫）');
    }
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
      // 照片只有一格，不用跳；JPEG 加 -ss 會整張沒輸出（手機 8.1.3、電腦 6.1 都重現）
      if (clip.type != ClipType.photo) ...[
        '-ss',
        frameToSeconds(_frameOf(clip)).toStringAsFixed(6),
      ],
      '-i',
      inputFor(clip.file),
      '-frames:v',
      '1',
      '-vf',
      scale,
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
        '做封面失敗（影片：${clip.file}，第 ${_frameOf(clip)} 格）\n'
        'ffmpeg ${result.arguments.join(' ')}\n'
        '回傳碼：${result.returnCode}\n${result.output}',
      );
    }
    try {
      final made = File(part);
      if (!await made.exists() || await made.length() == 0) {
        throw CoverException(
          '做封面時 FFmpeg 說成功，但沒有輸出畫面（影片可能沒有這一格）\n'
          '影片：${clip.file}，第 ${_frameOf(clip)} 格\n${result.output}',
        );
      }
      await made.rename(target);
    } on FileSystemException catch (e) {
      await _deleteQuietly(part);
      throw CoverException('封面改名失敗：$part → $target\n${_describe(e)}');
    }

    return CoverResult(target);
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
