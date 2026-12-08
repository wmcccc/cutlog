import '../logic/video_source.dart';

import 'dart:async';
import 'dart:io';

import '../logic/thumb_index.dart';
import 'media_runner.dart';

/// 縮圖高度（像素）；寬度照比例，FFmpeg 會自動把直拍轉正。
const int thumbHeight = 480;

/// 第一段同時跑幾個 FFmpeg。
const int coarseParallel = 4;

/// 一段做好的縮圖：照時間順序的檔案路徑。
class ThumbSet {
  const ThumbSet({required this.stage, required this.files});

  final ThumbStage stage;
  final List<String> files;
}

class ThumbnailException implements Exception {
  const ThumbnailException(this.message);

  /// 完整錯誤（含指令、FFmpeg 輸出）。
  final String message;

  @override
  String toString() => message;
}

class ThumbnailCancelledException implements Exception {
  const ThumbnailCancelledException([this.cancelErrors = const []]);

  /// 叫 FFmpeg 停下來時發生的錯誤（照樣算取消，但要記下來）。
  final List<String> cancelErrors;

  @override
  String toString() => cancelErrors.isEmpty
      ? '縮圖已取消'
      : '縮圖已取消，但停止 FFmpeg 時出錯：\n${cancelErrors.join('\n')}';
}

/// 一支影片的縮圖工作。兩個結果都要接（成功或錯誤）。
class ThumbJob {
  ThumbJob(
    this.coarse,
    this.fine, {
    required this._cancel,
    required this._pause,
    required this._resume,
  });

  /// 第一段（每 4 秒 1 張）。
  final Future<ThumbSet> coarse;

  /// 第二段（每秒 5 張）：第一段結束後才開始，全部做完才給結果。
  final Future<ThumbSet> fine;

  final Future<void> Function() _cancel;

  /// 取消還在跑的部分。重複呼叫、做完後呼叫都不會出錯。
  Future<void> cancel() => _cancel();

  final Future<void> Function() _pause;
  final void Function() _resume;

  /// 先不要做第二段（匯出時不搶 CPU）。第一段很短，照樣做完。
  ///
  /// FFmpeg 不能做到一半停著：正在做的第二段會停掉丟棄，[resume] 後重做。
  /// 停不掉時丟 [ThumbnailException]。重複呼叫、做完後呼叫都不會出錯。
  Future<void> pause() => _pause();

  void resume() => _resume();
}

/// 用 FFmpeg（CPU 解碼）抽縮圖，兩段式。
///
/// 放在 `<directory>/coarse/`、`<directory>/fine/`；做的時候先寫進 `.part`
/// 資料夾，全部做完才改名，所以讀到的一定是完整的一組。
class Thumbnailer {
  Thumbnailer(this.runner);

  final MediaRunner runner;

  /// 開始做 [videoPath] 的縮圖。參數不合理直接丟 [ArgumentError]。
  ThumbJob start({
    required String videoPath,
    required Duration videoLength,
    required String directory,
  }) {
    if (!videoPath.startsWith('/') && !isContentUri(videoPath)) {
      throw ArgumentError.value(videoPath, 'videoPath', '影片路徑必須是 / 開頭的完整路徑');
    }
    if (!directory.startsWith('/')) {
      throw ArgumentError.value(directory, 'directory', '縮圖資料夾必須是 / 開頭的完整路徑');
    }
    final times = coarseThumbTimes(videoLength);
    final run = _Run(runner, videoPath, directory);
    final prepared = run.prepare();
    final coarse = prepared.then((_) => run.coarse(times));
    final fine = coarse.then<void>((_) {}, onError: (_) {}).then((_) async {
      await prepared;
      return run.fine();
    });
    return ThumbJob(
      coarse,
      fine,
      cancel: run.cancel,
      pause: run.pause,
      resume: run.resume,
    );
  }
}

/// 一次工作的狀態。
class _Run {
  _Run(this.runner, this.videoPath, this.directory);

  final MediaRunner runner;
  final String videoPath;
  final String directory;

  bool _cancelled = false;
  final Set<FfmpegJob> _running = {};
  final List<String> _cancelErrors = [];

  /// 暫停中才有；繼續（或取消）時完成。
  Completer<void>? _gate;

  /// 正在跑的第二段；[_fineStopped] 是它有沒有被暫停停掉。
  FfmpegJob? _fineJob;
  bool _fineStopped = false;

  String get _coarseDir => '$directory/coarse';
  String get _fineDir => '$directory/fine';

  /// 清掉上次留下的，建好資料夾。
  Future<void> prepare() async {
    try {
      for (final sub in ['coarse', 'coarse.part', 'fine', 'fine.part']) {
        final d = Directory('$directory/$sub');
        if (await d.exists()) await d.delete(recursive: true);
      }
      await Directory(directory).create(recursive: true);
    } on FileSystemException catch (e) {
      throw ThumbnailException('準備縮圖資料夾失敗：$directory\n${_describe(e)}');
    }
  }

  Future<ThumbSet> coarse(List<Duration> times) async {
    final part = Directory('$_coarseDir.part');
    await _create(part);
    final queue = [for (var i = 0; i < times.length; i++) i];
    final failures = <String>[];

    Future<void> worker() async {
      while (queue.isNotEmpty && !_cancelled && failures.isEmpty) {
        final i = queue.removeAt(0);
        final args = [
          '-ss',
          '${times[i].inSeconds}',
          '-i',
          videoPath,
          '-frames:v',
          '1',
          '-vf',
          'scale=-2:$thumbHeight',
          '-q:v',
          '4',
          '${part.path}/${_coarseName(i)}',
        ];
        final problem = await _runFfmpeg(args, '第一段縮圖');
        if (problem != null) failures.add(problem);
      }
    }

    await Future.wait([for (var i = 0; i < coarseParallel; i++) worker()]);
    if (_cancelled) await _throwCancelled(part);
    if (failures.isNotEmpty) await _fail(part, failures.join('\n\n'));

    // 最後一張可能沒做出來（跳到的秒數已經沒有畫面）；中間不能缺。
    final names = await _names(part);
    var count = 0;
    while (names.contains(_coarseName(count))) {
      count++;
    }
    if (count == 0) {
      await _fail(part, '第一段縮圖做出 0 張：$videoPath');
    }
    if (count < times.length - 1) {
      await _fail(
        part,
        '第一段縮圖少了 ${_coarseName(count)}（應有 ${times.length} 張，'
        '只有前 $count 張連續）：$videoPath',
      );
    }
    await _publish(part, _coarseDir);
    return ThumbSet(
      stage: ThumbStage.coarse,
      files: [for (var i = 0; i < count; i++) '$_coarseDir/${_coarseName(i)}'],
    );
  }

  Future<ThumbSet> fine() async {
    final part = Directory('$_fineDir.part');
    final args = [
      '-i',
      videoPath,
      '-vf',
      'fps=$fineThumbsPerSecond,scale=-2:$thumbHeight',
      '-q:v',
      '4',
      '${part.path}/f_%04d.jpg',
    ];
    while (true) {
      while (_gate != null) {
        await _gate!.future;
      }
      if (_cancelled) throw ThumbnailCancelledException(_cancelErrors);
      await _create(part);
      // 建資料夾的時候可能剛好被取消或暫停
      if (_cancelled) await _throwCancelled(part);
      if (_gate != null) continue;

      _fineStopped = false;
      final problem = await _runFfmpeg(
        args,
        '第二段縮圖',
        onStarted: (job) => _fineJob = job,
      );
      _fineJob = null;
      if (_cancelled) await _throwCancelled(part);
      if (!_fineStopped) {
        if (problem != null) await _fail(part, problem);
        break;
      }
      // 被暫停停掉的：就算回報成功也可能不完整，丟掉重做
      final deleteError = await _delete(part);
      if (deleteError != null) throw ThumbnailException(deleteError);
    }

    final names = (await _names(part)).toList()..sort();
    if (names.isEmpty) await _fail(part, '第二段縮圖做出 0 張：$videoPath');
    for (var i = 0; i < names.length; i++) {
      final expected = _fineName(i);
      if (names[i] != expected) {
        await _fail(
          part,
          '第二段縮圖少了 $expected（共 ${names.length} 個檔案，'
          '第 ${i + 1} 個是 ${names[i]}）：$videoPath',
        );
      }
    }
    await _publish(part, _fineDir);
    return ThumbSet(
      stage: ThumbStage.fine,
      files: [for (final n in names) '$_fineDir/$n'],
    );
  }

  Future<void> pause() async {
    if (_cancelled || _gate != null) return;
    _gate = Completer<void>();
    final job = _fineJob;
    if (job == null) return;
    // 要先記下：停下來的結果可能比 cancel 先回來
    _fineStopped = true;
    try {
      await job.cancel();
    } catch (e, st) {
      _fineStopped = false;
      throw ThumbnailException('停不下第二段縮圖（會跟匯出一起搶 CPU）\n$e\n$st');
    }
  }

  void resume() {
    _gate?.complete();
    _gate = null;
  }

  Future<void> cancel() async {
    if (_cancelled) return;
    _cancelled = true;
    resume(); // 暫停中的要叫醒，才結束得了
    for (final job in _running.toList()) {
      try {
        await job.cancel();
      } catch (e, st) {
        _cancelErrors.add('$e\n$st');
      }
    }
  }

  /// 跑一個 FFmpeg；成功回傳 null，失敗回傳完整錯誤。取消的不算失敗。
  Future<String?> _runFfmpeg(
    List<String> args,
    String what, {
    void Function(FfmpegJob job)? onStarted,
  }) async {
    final command = args.join(' ');
    final FfmpegJob job;
    try {
      job = runner.startFfmpeg(args);
    } catch (e, st) {
      return '$what失敗：FFmpeg 無法啟動\n指令：$command\n$e\n$st';
    }
    _running.add(job);
    onStarted?.call(job);
    try {
      final result = await job.result;
      if (_cancelled || result.cancelled || result.success) return null;
      return '$what失敗：FFmpeg 回傳碼 ${result.returnCode}\n'
          '指令：$command\n輸出：\n${result.output}';
    } catch (e, st) {
      if (_cancelled) return null;
      return '$what失敗：FFmpeg 丟出例外\n指令：$command\n$e\n$st';
    } finally {
      _running.remove(job);
    }
  }

  Future<void> _create(Directory d) async {
    try {
      await d.create(recursive: true);
    } on FileSystemException catch (e) {
      throw ThumbnailException('建不了縮圖資料夾 ${d.path}：${_describe(e)}');
    }
  }

  Future<Set<String>> _names(Directory d) async {
    try {
      return {
        await for (final e in d.list())
          if (e is File) e.uri.pathSegments.last,
      };
    } on FileSystemException catch (e) {
      throw ThumbnailException('讀不了縮圖資料夾 ${d.path}：${_describe(e)}');
    }
  }

  /// `.part` 改名成正式資料夾。
  Future<void> _publish(Directory part, String target) async {
    try {
      await part.rename(target);
    } on FileSystemException catch (e) {
      await _fail(part, '縮圖資料夾改名失敗：${part.path} → $target\n${_describe(e)}');
    }
  }

  Future<Never> _throwCancelled(Directory part) async {
    final deleteError = await _delete(part);
    if (deleteError != null) _cancelErrors.add(deleteError);
    throw ThumbnailCancelledException(_cancelErrors);
  }

  /// 刪掉做一半的，丟出錯誤（刪不掉也寫進去）。
  Future<Never> _fail(Directory part, String message) async {
    final deleteError = await _delete(part);
    throw ThumbnailException(
      deleteError == null ? message : '$message\n\n另外，$deleteError',
    );
  }

  Future<String?> _delete(Directory d) async {
    try {
      if (await d.exists()) await d.delete(recursive: true);
      return null;
    } on FileSystemException catch (e) {
      return '刪不掉做一半的縮圖 ${d.path}：${_describe(e)}';
    }
  }

  static String _coarseName(int i) => 'c_${i.toString().padLeft(4, '0')}.jpg';

  /// FFmpeg 的 `%04d` 從 1 開始。
  static String _fineName(int i) =>
      'f_${(i + 1).toString().padLeft(4, '0')}.jpg';

  static String _describe(FileSystemException e) =>
      '${e.message}${e.osError == null ? '' : '（${e.osError}）'}';
}
