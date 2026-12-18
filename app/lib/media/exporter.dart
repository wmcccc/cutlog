import 'dart:io';
import 'dart:math';
import 'dart:ui' show Size;

import '../logic/clip.dart';
import '../logic/export_command.dart';
import '../logic/export_text.dart';
import '../logic/text_item.dart';
import '../logic/timestamp.dart';
import '../logic/video_source.dart';
import 'media_runner.dart';
import 'photo_size.dart';
import 'text_png.dart';
import 'text_render.dart';
import 'video_info.dart';

class ExportResult {
  const ExportResult({
    required this.outputPath,
    required this.encoderUsed,
    this.hardwareFailure,
    this.textCleanupFailure,
  });

  final String outputPath;
  final Encoder encoderUsed;

  /// 改用 x264 時才有：硬體失敗的完整錯誤。
  final String? hardwareFailure;

  /// 影片做好了，但文字暫存圖片刪不掉時：完整原因（下次開 app 會再清）。
  final String? textCleanupFailure;
}

class ExportException implements Exception {
  const ExportException(this.message);

  /// 兩次都失敗時，兩份完整錯誤都在裡面。
  final String message;

  @override
  String toString() => message;
}

class ExportCancelledException implements Exception {
  const ExportCancelledException({this.hardwareFailure});

  /// 硬體已經失敗、改用 x264 時才取消：硬體失敗的完整錯誤。
  final String? hardwareFailure;

  @override
  String toString() => '匯出已取消';
}

class CleanupReport {
  const CleanupReport({required this.deleted, required this.failures});

  final List<String> deleted;
  final List<String> failures;
}

/// 這次匯出應該做出什麼，驗證輸出時對照。
class _Plan {
  const _Plan({required this.canvas, required this.frames});

  final ExportCanvas canvas;

  /// 總格數（[exportFps]）。
  final int frames;
}

/// 整條時間軸沒有影片（只有黑白、照片）時用的影像位元率。
const int defaultBitrate = 10000000;

/// 一段原片讀到的資訊：黑白兩個都沒有；照片只有大小；影片和定格都有。
class _Probed {
  const _Probed({this.video, this.size});

  final VideoInfo? video;
  final ({int width, int height})? size;
}

/// 暫存檔（還沒驗證完的匯出）的結尾。
const tempSuffix = '.cutlog-tmp.mp4';

/// 匯出：先寫暫存檔，驗證通過才改成正式檔名。
///
/// 硬體編碼失敗（不是使用者取消）就改用 x264 重跑。
String? _noFontProblem(String font) => null;

class Exporter {
  Exporter(
    this.runner, {
    this.writeText = writeTextPng,
    this.fontProblem = _noFontProblem,
  });

  final MediaRunner runner;

  /// 問一個字型能不能畫：能畫回傳 null，不能畫回傳完整原因（原檔不見、還沒載入…）。
  /// 匯出遇到不能畫的字型一定停下來，不會默默改用思源黑體。
  /// 預設什麼都不擋（單元測試用）；app 裡由 `exporterProvider` 接上真的字型狀態。
  final String? Function(String font) fontProblem;

  /// 把一句文字畫成 PNG 檔；測試時換成假的。
  final TextPngWriter writeText;

  /// 文字暫存圖片放的資料夾（只放這個 app 自己畫的圖，匯出結束就整個刪掉）。
  static String textDirectoryFor(String base) => '$base/text-tmp';

  bool _busy = false;
  bool _cancelRequested = false;
  FfmpegJob? _job;

  /// 把 [clips]（整條時間軸）接起來匯出到 `<baseDirectory>/cutlog/<fileName>`。
  ///
  /// 檔名或上層路徑不合法丟 [ArgumentError]；剪點不合理丟 [ClipException]；
  /// 使用者取消丟 [ExportCancelledException]；有片段打不開、其他失敗丟
  /// [ExportException]（訊息有第幾段和完整錯誤）。
  Future<ExportResult> export(
    List<Clip> clips, {
    List<TextItem> texts = const [],
    List<TimestampCue> stamps = const [],
    TextLook stampLook = defaultTimestampLook,
    required String baseDirectory,
    required String fileName,
  }) async {
    _checkFileName(fileName);
    final base = _checkBaseDirectory(baseDirectory);

    if (_busy) {
      throw const ExportException('已經有匯出正在進行，請等它結束或先取消');
    }
    _busy = true;
    _cancelRequested = false;
    try {
      // 複製一份：匯出途中時間軸改了也不影響這次
      return await _run(
        List.of(clips),
        List.of(texts),
        List.of(stamps),
        stampLook,
        base: base,
        fileName: fileName,
      );
    } finally {
      _busy = false;
      _job = null;
    }
  }

  /// 取消目前的匯出。沒有匯出時、重複呼叫、匯出剛好結束時，都不會出錯。
  Future<void> cancel() async {
    if (!_busy) return;
    _cancelRequested = true;
    await _job?.cancel();
  }

  /// /a/b.mp4 → /a/b.cutlog-tmp.mp4
  static String tempPathFor(String outputPath) {
    if (!outputPath.endsWith('.mp4')) {
      throw ArgumentError('輸出檔必須是 .mp4（副檔名只能小寫）：$outputPath');
    }
    if (outputPath.endsWith(tempSuffix)) {
      throw ArgumentError('這已經是暫存檔名：$outputPath');
    }
    return '${outputPath.substring(0, outputPath.length - 4)}$tempSuffix';
  }

  /// 開 app 時清殘留：只刪 [directory] 裡（不進子資料夾）結尾是 .cutlog-tmp.mp4 的檔案。
  /// 刪不掉的不丟例外，記在 [CleanupReport.failures]。
  static Future<CleanupReport> deleteLeftoverTempFiles(
    Directory directory,
  ) async {
    final deleted = <String>[];
    final failures = <String>[];
    if (!directory.existsSync()) {
      return CleanupReport(deleted: deleted, failures: failures);
    }
    try {
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith(tempSuffix)) continue;
        try {
          await entity.delete();
          deleted.add(entity.path);
        } on FileSystemException catch (e) {
          failures.add('刪不掉 ${entity.path}：${_describe(e)}');
        }
      }
    } on FileSystemException catch (e) {
      failures.add('讀不了資料夾 ${directory.path}：${_describe(e)}');
    }
    return CleanupReport(deleted: deleted, failures: failures);
  }

  /// 開 app 時清文字暫存圖片：整個 [textDirectoryFor] 資料夾刪掉，別的東西不動。
  /// 刪不掉的不丟例外，記在 [CleanupReport.failures]。
  static Future<CleanupReport> deleteLeftoverTextImages(String base) async {
    final dir = textDirectoryFor(base);
    final existed = Directory(dir).existsSync();
    final failure = await _removeDirectory(dir);
    return CleanupReport(
      deleted: existed && failure == null ? [dir] : const [],
      failures: [?failure],
    );
  }

  /// 刪掉資料夾。本來就沒有回傳 null，刪不掉回傳完整原因。
  static Future<String?> _removeDirectory(String path) async {
    final dir = Directory(path);
    if (!dir.existsSync()) return null;
    try {
      await dir.delete(recursive: true);
      return null;
    } on FileSystemException catch (e) {
      return '刪不掉文字暫存資料夾 $path：${_describe(e)}';
    }
  }

  // ---------------------------------------------------------------------------

  Future<ExportResult> _run(
    List<Clip> clips,
    List<TextItem> texts,
    List<TimestampCue> stamps,
    TextLook stampLook, {
    required String base,
    required String fileName,
  }) async {
    if (clips.isEmpty) throw const ExportException('時間軸沒有片段，不能匯出');
    final cutlogDir = '$base/cutlog';
    _prepareDirectories(base, cutlogDir);
    final finalPath = '$cutlogDir/$fileName';
    _checkFinalPathFree(finalPath);

    final infos = await _readSources(clips);
    final sources = [
      for (var i = 0; i < clips.length; i++)
        ExportSource(
          clip: clips[i],
          videoLength: infos[i].video?.lengthInFrames ?? 0,
          hasAudio: infos[i].video?.hasAudio ?? false,
          flattenOnBlack: infos[i].video?.isGif ?? false,
        ),
    ];
    // 黑白不算畫面大小；整條都是黑白就是 1080×1920 直的
    final sizes = [for (final info in infos) ?info.size];
    final plan = _Plan(
      canvas: sizes.isEmpty
          ? const ExportCanvas(1080, 1920)
          : exportCanvas(sizes),
      frames: exportFrameCounts(clips).fold(0, (sum, n) => sum + n),
    );
    // 用所有影片裡最大的位元率：寧願檔案大，不讓畫質掉；沒有影片就用預設值
    final bitrates = [for (final info in infos) ?info.video?.bitrate];
    final bitrate = bitrates.isEmpty ? defaultBitrate : bitrates.reduce(max);

    final tmpPath = tempPathFor(finalPath);
    final staleError = await _deleteIfExists(tmpPath);
    if (staleError != null) throw ExportException(staleError);

    final textDir = textDirectoryFor(base);
    final staleText = await _removeDirectory(textDir);
    if (staleText != null) throw ExportException(staleText);

    final ExportResult result;
    try {
      final images = await _prepareTextImages(
        clips,
        texts,
        stamps,
        stampLook,
        plan.canvas,
        textDir,
      );
      result = await _encode(
        sources,
        plan,
        bitrate,
        tmpPath,
        finalPath,
        images,
      );
    } catch (e) {
      // 成功、失敗、取消，文字暫存圖片都要刪；刪不掉的原因接在原本的錯誤後面
      final cleanup = await _removeDirectory(textDir);
      if (cleanup == null) rethrow;
      if (e is ExportCancelledException) {
        throw ExportException('匯出已取消，但$cleanup');
      }
      throw ExportException(
        '${e is ExportException ? e.message : e}\n\n另外，$cleanup',
      );
    }
    final cleanup = await _removeDirectory(textDir);
    if (cleanup == null) return result;
    return ExportResult(
      outputPath: result.outputPath,
      encoderUsed: result.encoderUsed,
      hardwareFailure: result.hardwareFailure,
      textCleanupFailure: cleanup,
    );
  }

  /// 每句文字、每個時間戳畫成一張透明 PNG（存在 [textDir]），回傳要疊的清單：
  /// 先文字（照疊放順序），再時間戳（疊在最上面）。整張在畫面外的不畫。
  /// 任何一張出錯都停下來，附上是哪一句（或哪個時間戳）和完整錯誤。
  Future<List<ExportTextImage>> _prepareTextImages(
    List<Clip> clips,
    List<TextItem> texts,
    List<TimestampCue> stamps,
    TextLook stampLook,
    ExportCanvas canvas,
    String textDir,
  ) async {
    final List<ExportTextCue> cues;
    final List<ExportStampCue> stampCues;
    try {
      cues = exportTextCues(clips, texts);
      stampCues = exportStampCues(clips, stamps);
    } on TextException catch (e) {
      throw ExportException(e.message);
    }
    _checkFonts(cues, texts, stampCues, stampLook);
    if (cues.length > maxExportTexts) {
      throw ExportException(
        '匯出的文字有 ${cues.length} 句，一次最多 $maxExportTexts 句'
        '（再多手機會當掉）。請刪掉一些文字再匯出。',
      );
    }
    if (cues.length + stampCues.length > maxExportTexts) {
      throw ExportException(
        '匯出要疊的圖有 ${cues.length + stampCues.length} 張'
        '（文字 ${cues.length} 句＋時間戳 ${stampCues.length} 段），'
        '一次最多 $maxExportTexts 張（再多手機會當掉）。'
        '請刪掉一些文字，或先關掉時間戳再匯出。',
      );
    }
    final frame = Size(canvas.width.toDouble(), canvas.height.toDouble());
    final planned = <_PlannedImage>[];

    void plan(String what, String text, TextLook look, int start, int end) {
      try {
        final rect = textImageRect(layoutText(text, look), look, frame);
        final visible = ExportTextImage(
          path: '',
          x: rect.x,
          y: rect.y,
          width: rect.width,
          height: rect.height,
          start: start,
          end: end,
        ).visibleIn(canvas.width, canvas.height);
        if (visible) {
          planned.add(
            _PlannedImage(
              what: what,
              text: text,
              look: look,
              rect: rect,
              start: start,
              end: end,
            ),
          );
        }
      } on TextException catch (e) {
        throw ExportException('$what：${e.message}');
      }
    }

    for (final cue in cues) {
      final text = texts[cue.index];
      plan(
        '第 ${cue.index + 1} 句文字「${text.text}」',
        text.text,
        text.look,
        cue.start,
        cue.end,
      );
    }
    for (final cue in stampCues) {
      plan('時間戳「${cue.label}」', cue.label, stampLook, cue.start, cue.end);
    }
    if (planned.isEmpty) return const [];

    final scale = canvas.width / textReferenceWidth;
    try {
      await Directory(textDir).create();
    } on FileSystemException catch (e) {
      throw ExportException('建不了文字暫存資料夾 $textDir：${_describe(e)}');
    }
    final images = <ExportTextImage>[];
    for (var k = 0; k < planned.length; k++) {
      if (_cancelRequested) throw const ExportCancelledException();
      final p = planned[k];
      final path = '$textDir/t$k.png';
      try {
        await writeText(p.text, p.look, scale: scale, path: path);
      } catch (e, stack) {
        throw ExportException('${p.what}畫成圖片失敗：$e\n$stack');
      }
      images.add(
        ExportTextImage(
          path: path,
          x: p.rect.x,
          y: p.rect.y,
          width: p.rect.width,
          height: p.rect.height,
          start: p.start,
          end: p.end,
        ),
      );
    }
    return images;
  }

  /// 每一句文字（包括整張在畫面外、不會畫的）和時間戳用的字型都要能畫，
  /// 不能的一次列完（哪幾句、完整原因）再停下來。
  void _checkFonts(
    List<ExportTextCue> cues,
    List<TextItem> texts,
    List<ExportStampCue> stampCues,
    TextLook stampLook,
  ) {
    final lines = <String>[];
    for (final cue in cues) {
      final text = texts[cue.index];
      final problem = fontProblem(text.look.font);
      if (problem != null) {
        lines.add(
          '第 ${cue.index + 1} 句文字「${text.text}」用的字型 ${text.look.font}：$problem',
        );
      }
    }
    if (stampCues.isNotEmpty) {
      final problem = fontProblem(stampLook.font);
      if (problem != null) {
        lines.add('時間戳用的字型 ${stampLook.font}：$problem');
      }
    }
    if (lines.isEmpty) return;
    throw ExportException('有字型讀不到，不能匯出（不會偷偷換成思源黑體）：\n${lines.join('\n')}');
  }

  /// 依序試硬體編碼、x264，成功就發佈成品。
  Future<ExportResult> _encode(
    List<ExportSource> sources,
    _Plan plan,
    int bitrate,
    String tmpPath,
    String finalPath,
    List<ExportTextImage> images,
  ) async {
    String? hardwareFailure;
    try {
      for (final encoder in Encoder.values) {
        if (_cancelRequested) throw const ExportCancelledException();

        final args = buildExportArguments(
          sources,
          canvas: plan.canvas,
          bitrate: bitrate,
          outputPath: tmpPath,
          encoder: encoder,
          textImages: images,
        );
        final failure = await _attempt(plan, args, tmpPath, encoder);
        if (failure == null) {
          await _publish(tmpPath, finalPath);
          return ExportResult(
            outputPath: finalPath,
            encoderUsed: encoder,
            hardwareFailure: hardwareFailure,
          );
        }

        // 這一輪失敗：先清掉半成品，再決定要不要換 x264
        final deleteError = await _deleteIfExists(tmpPath);
        if (deleteError != null) {
          throw ExportException('$failure\n\n另外，$deleteError');
        }
        if (encoder == Encoder.hardware) {
          hardwareFailure = failure;
        } else {
          throw ExportException(
            '硬體編碼與 x264 都失敗了。\n\n'
            '【硬體編碼】\n$hardwareFailure\n\n【x264】\n$failure',
          );
        }
      }
      throw StateError('不會走到這裡');
    } on ExportCancelledException {
      throw ExportCancelledException(hardwareFailure: hardwareFailure);
    } catch (e, stack) {
      // 硬體沒失敗過，或訊息裡已經有硬體原因：原樣往外丟
      final hardware = hardwareFailure;
      if (hardware == null || '$e'.contains(hardware)) rethrow;
      final what = e is ExportException ? e.message : '$e\n$stack';
      throw ExportException('$what\n\n【硬體編碼】\n$hardware');
    }
  }

  /// 讀每一段原片的資訊（同一支只讀一次）。有打不開的就全部列出來、不匯出。
  Future<List<_Probed>> _readSources(List<Clip> clips) async {
    final read = <String, _Probed>{};
    final broken = <String, Object>{};
    final infos = <_Probed>[];
    final problems = <String>[];
    for (var i = 0; i < clips.length; i++) {
      if (_cancelRequested) throw const ExportCancelledException();
      final clip = clips[i];
      if (clip.isSolid) {
        infos.add(const _Probed());
        continue;
      }
      // 同一個檔案當照片和當影片讀法不同，key 要分開
      final key =
          '${clip.type == ClipType.photo ? 'photo' : 'video'}:${clip.file}';
      if (!read.containsKey(key) && !broken.containsKey(key)) {
        try {
          if (clip.type == ClipType.photo) {
            read[key] = _Probed(size: await readPhotoSize(runner, clip.file));
          } else {
            _checkSource(clip.file);
            final video = await readVideoInfo(runner, clip.file);
            read[key] = _Probed(
              video: video,
              size: (width: video.displayWidth, height: video.displayHeight),
            );
          }
        } on ExportException catch (e) {
          broken[key] = e;
        } on MediaProbeException catch (e) {
          broken[key] = e;
        } on PhotoReadException catch (e) {
          broken[key] = e;
        }
      }
      if (read[key] case final info?) {
        infos.add(info);
      } else {
        problems.add('第 ${i + 1} 段打不開：\n${broken[key]}');
      }
    }
    if (_cancelRequested) throw const ExportCancelledException();
    if (problems.isNotEmpty) {
      throw ExportException(
        '有 ${problems.length} 段打不開，沒有匯出。\n\n${problems.join('\n\n')}',
      );
    }
    return infos;
  }

  /// 跑一次 FFmpeg 並驗證輸出。成功回傳 null，失敗回傳完整的失敗說明。
  /// 使用者取消時清掉暫存檔並丟 [ExportCancelledException]。
  Future<String?> _attempt(
    _Plan plan,
    List<String> args,
    String tmpPath,
    Encoder encoder,
  ) async {
    final name = _encoderName(encoder);
    final command = 'ffmpeg ${args.join(' ')}';

    final job = runner.startFfmpeg(args);
    _job = job;
    final MediaResult result;
    try {
      result = await job.result;
    } catch (e) {
      final deleteError = await _deleteIfExists(tmpPath);
      throw ExportException(
        '用 $name 匯出時 FFmpeg 發生例外：$e\n指令：$command'
        '${deleteError == null ? '' : '\n\n另外，$deleteError'}',
      );
    } finally {
      _job = null;
    }

    if (result.cancelled || (_cancelRequested && !result.success)) {
      final deleteError = await _deleteIfExists(tmpPath);
      if (deleteError != null) {
        throw ExportException('匯出已取消，但$deleteError');
      }
      throw const ExportCancelledException();
    }
    if (!result.success) {
      return '用 $name 匯出失敗：FFmpeg 回傳碼 ${result.returnCode}\n'
          '指令：$command\n輸出：\n${result.output}';
    }

    final problem = await _verifyOutput(plan, tmpPath);
    if (problem != null) {
      return '用 $name 匯出失敗：FFmpeg 回報成功，但輸出檔不能用：$problem\n'
          '指令：$command\n輸出：\n${result.output}';
    }
    return null;
  }

  /// 輸出檔沒問題回傳 null，否則回傳原因。
  Future<String?> _verifyOutput(_Plan plan, String tmpPath) async {
    final file = File(tmpPath);
    if (!file.existsSync()) return '沒有產生輸出檔 $tmpPath';
    if (file.lengthSync() == 0) return '輸出檔是空的（0 位元組）：$tmpPath';

    final VideoInfo output;
    try {
      output = await readVideoInfo(runner, tmpPath);
    } on MediaProbeException catch (e) {
      return e.message;
    }

    final expected = plan.frames / exportFps;
    // 每段的格數是指令指定的，只允許差 1 格；
    // 再加 0.00001 秒，因為 ffprobe 的長度只印到小數點後 6 位。
    const tolerance = 1 / exportFps + 0.00001;
    if ((output.videoSeconds - expected).abs() > tolerance) {
      return '長度不對：應該是 $expected 秒，實際 ${output.videoSeconds} 秒'
          '（誤差上限 $tolerance 秒）';
    }
    final canvas = plan.canvas;
    if (output.displayWidth != canvas.width ||
        output.displayHeight != canvas.height) {
      return '解析度（轉正後）不對：應該是 $canvas，'
          '輸出 ${output.displayWidth}×${output.displayHeight}';
    }
    if ((output.fps - exportFps).abs() > 0.5) {
      return '幀率不對：應該是 $exportFps，輸出 ${output.fps}';
    }
    if (!output.hasAudio) return '輸出沒有音軌';
    return null;
  }

  /// 暫存檔改成正式檔名。改名前再確認一次正式檔名沒被佔走（改名會直接覆蓋）。
  Future<void> _publish(String tmpPath, String finalPath) async {
    if (FileSystemEntity.typeSync(finalPath) != FileSystemEntityType.notFound) {
      final deleteError = await _deleteIfExists(tmpPath);
      throw ExportException(
        '輸出檔已存在，不覆蓋：$finalPath'
        '${deleteError == null ? '' : '\n\n另外，$deleteError'}',
      );
    }
    try {
      await File(tmpPath).rename(finalPath);
    } on FileSystemException catch (e) {
      final deleteError = await _deleteIfExists(tmpPath);
      throw ExportException(
        '暫存檔改名失敗：$tmpPath → $finalPath\n${_describe(e)}'
        '${deleteError == null ? '' : '\n\n另外，$deleteError'}',
      );
    }
  }

  void _checkSource(String path) {
    // 相簿位置不是檔案路徑，打不開時接下來的 ffprobe 會報完整錯誤
    if (isContentUri(path)) return;
    switch (FileSystemEntity.typeSync(path)) {
      case FileSystemEntityType.notFound:
        throw ExportException('原片不存在：$path');
      case FileSystemEntityType.directory:
        throw ExportException('原片是資料夾，不是影片檔：$path');
      default:
        return;
    }
  }

  void _prepareDirectories(String base, String cutlogDir) {
    switch (FileSystemEntity.typeSync(base)) {
      case FileSystemEntityType.notFound:
        throw ExportException('上層資料夾不存在：$base');
      case FileSystemEntityType.directory:
        break;
      default:
        throw ExportException('上層資料夾不是資料夾：$base');
    }
    switch (FileSystemEntity.typeSync(cutlogDir)) {
      case FileSystemEntityType.directory:
        return;
      case FileSystemEntityType.notFound:
        try {
          Directory(cutlogDir).createSync();
        } on FileSystemException catch (e) {
          throw ExportException('建不了資料夾 $cutlogDir：${_describe(e)}');
        }
      default:
        throw ExportException('$cutlogDir 已經有一個檔案，不能建立同名資料夾');
    }
  }

  void _checkFinalPathFree(String finalPath) {
    switch (FileSystemEntity.typeSync(finalPath)) {
      case FileSystemEntityType.notFound:
        return;
      case FileSystemEntityType.directory:
        throw ExportException('輸出位置是一個資料夾：$finalPath');
      default:
        throw ExportException('輸出檔已存在，不覆蓋：$finalPath');
    }
  }

  /// 檔案存在才刪。刪不掉回傳說明，成功或本來就沒有回傳 null。
  Future<String?> _deleteIfExists(String path) async {
    try {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) return null;
      if (type == FileSystemEntityType.directory) {
        return '暫存檔的位置是資料夾，不刪：$path';
      }
      await File(path).delete();
      return null;
    } on FileSystemException catch (e) {
      return '刪不掉暫存檔 $path：${_describe(e)}';
    }
  }

  static void _checkFileName(String name) {
    if (name.trim().isEmpty) throw ArgumentError('檔名是空的');
    if (name.contains('/') || name.contains(r'\')) {
      throw ArgumentError('檔名不能含斜線：$name');
    }
    if (name.contains('\u0000')) throw ArgumentError('檔名含有空字元，不能使用');
    if (name == '.' || name == '..') throw ArgumentError('檔名不合法：$name');
    // 只收小寫：存相簿那邊只認小寫 .mp4，大寫匯出了也存不進相簿
    if (!name.endsWith('.mp4') || name == '.mp4') {
      throw ArgumentError('檔名必須是「名稱.mp4」（副檔名只能小寫）：$name');
    }
    if (name.endsWith(tempSuffix)) {
      throw ArgumentError('$tempSuffix 結尾的檔名是暫存檔專用：$name');
    }
    // 系統把點開頭的檔案當隱藏檔：匯出得了，但存進相簿也看不到
    if (name.startsWith('.')) {
      throw ArgumentError('點開頭的檔名在相簿裡看不到：$name');
    }
  }

  static String _checkBaseDirectory(String path) {
    if (!path.startsWith('/')) {
      throw ArgumentError('上層資料夾必須是絕對路徑（以 / 開頭）：$path');
    }
    if (path.contains('\u0000')) {
      throw ArgumentError('上層資料夾含有空字元，不能使用');
    }
    final trimmed = path.replaceFirst(RegExp(r'/+$'), '');
    return trimmed.isEmpty ? '' : trimmed;
  }

  static String _encoderName(Encoder encoder) =>
      encoder == Encoder.hardware ? 'h264_mediacodec（硬體）' : 'libx264';

  static String _describe(FileSystemException e) =>
      '${e.message}${e.osError == null ? '' : '（${e.osError}）'}';
}

/// 排好、要畫成圖片的一張（文字或時間戳）。
class _PlannedImage {
  const _PlannedImage({
    required this.what,
    required this.text,
    required this.look,
    required this.rect,
    required this.start,
    required this.end,
  });

  /// 出錯時用來說是哪一張（例：`第 2 句文字「你好」`、`時間戳「2026.12.20 09:41」`）。
  final String what;
  final String text;
  final TextLook look;
  final ({int x, int y, int width, int height}) rect;
  final int start;
  final int end;
}
