// 手機上的整合測試入口（不進正式 app）。
// 打包：flutter build apk --release --target device_test/main.dart
// 只測存相簿：再加 --dart-define=GALLERY_ONLY=true
// 只測 P6（存到一半被關掉）：再加 --dart-define=P6_ONLY=true
// 結果印在 logcat，每行開頭是 CUTLOG_TEST。
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/logic/clip.dart';
import 'package:app/logic/export_command.dart';
import 'package:app/logic/frame_time.dart';
import 'package:app/media/exporter.dart';
import 'package:app/media/ffmpeg_kit_runner.dart';
import 'package:app/media/gallery_saver.dart';
import 'package:app/media/media_runner.dart';
import 'package:app/media/video_info.dart';
import 'package:flutter/material.dart';

const _root = '/storage/emulated/0';
const landscape = '$_root/DCIM/Camera/VID_20261124_111521.mp4';
const portrait = '$_root/DCIM/Camera/VID_20261126_064721.mp4';
const longVideo = '$_root/DCIM/Camera/lv_0_20261108163133.mp4';
const chinesePath = '$_root/Pictures/Gallery/owner/我/VID_20240304_154405.mp4';

const galleryOnly = bool.fromEnvironment('GALLERY_ONLY');
const p6Only = bool.fromEnvironment('P6_ONLY');

/// P6 假檔案大小（MB）：要大到寫入要好幾秒，adb 才來得及關掉。
const killFileMegabytes = 4096;

final runner = FfmpegKitRunner();
final status = ValueNotifier<String>('測試中…');
int passed = 0;
int failed = 0;
int recorded = 0;

void log(String message) {
  for (final line in message.split('\n')) {
    print('CUTLOG_TEST $line');
  }
}

void pass(String name, [String detail = '']) {
  passed++;
  log('PASS $name${detail.isEmpty ? '' : '\n$detail'}');
}

void fail(String name, String detail) {
  failed++;
  log('FAIL $name\n$detail');
}

/// 只記錄數字、不判斷對錯（之後再決定門檻）。
void note(String name, String detail) {
  recorded++;
  log('NOTE $name\n$detail');
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: ValueListenableBuilder<String>(
            valueListenable: status,
            builder: (context, value, _) => Text(value),
          ),
        ),
      ),
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) => _runAll());
}

Future<void> _runAll() async {
  log('START');
  try {
    final base = await _environment();
    if (base == null) return;
    if (galleryOnly || p6Only) {
      await _gallery(base);
      return;
    }
    if (await _leftoverCheck(base)) return;
    final sources = await _sources();
    if (sources == null) return;
    await _runnerBasics(base);
    await _exports(base, sources);
    await _cancels(base, sources);
    await _consecutive(base, sources);
    await _killWindow(base, sources);
  } catch (e, stack) {
    fail('測試程式本身出錯', '$e\n$stack');
  } finally {
    log('SUMMARY pass=$passed fail=$failed note=$recorded');
    log('DONE');
    status.value = '完成：通過 $passed，失敗 $failed，記錄 $recorded';
  }
}

// ---------------------------------------------------------------------------
// 29. 暫存資料夾

Future<String?> _environment() async {
  final temp = Directory.systemTemp.path;
  final base = '$temp/devtest';
  try {
    Directory(base).createSync(recursive: true);
    final probe = File('$base/write_test.txt')..writeAsStringSync('ok');
    probe.deleteSync();
    pass('29 暫存資料夾可寫', 'Directory.systemTemp = $temp');
    return base;
  } on FileSystemException catch (e) {
    fail('29 暫存資料夾可寫', 'Directory.systemTemp = $temp\n$e');
    return null;
  }
}

// ---------------------------------------------------------------------------
// 28. 上次被強制關掉留下的暫存檔

/// 有殘留時只驗清理，回傳 true 讓這次啟動到此為止。
Future<bool> _leftoverCheck(String base) async {
  final cutlog = Directory('$base/cutlog');
  final leftovers = cutlog.existsSync()
      ? cutlog
            .listSync()
            .map((e) => e.path)
            .where((p) => p.endsWith(tempSuffix))
            .toList()
      : <String>[];
  if (leftovers.isEmpty) {
    log('INFO 沒有殘留的暫存檔（第 28 項要在強制關掉之後的下一次啟動才驗）');
    if (cutlog.existsSync()) cutlog.deleteSync(recursive: true);
    return false;
  }
  final report = await Exporter.deleteLeftoverTempFiles(cutlog);
  final remaining = cutlog
      .listSync()
      .where((e) => e.path.endsWith(tempSuffix))
      .toList();
  final detail = '殘留：$leftovers\n刪掉：${report.deleted}\n失敗：${report.failures}';
  if (remaining.isEmpty && report.failures.isEmpty) {
    pass('28 強制關掉後的殘留暫存檔，下次啟動清得掉', detail);
  } else {
    fail('28 強制關掉後的殘留暫存檔，下次啟動清得掉', detail);
  }
  return true;
}

// ---------------------------------------------------------------------------
// 11～14、30. 原片資訊

class Source {
  Source(this.path, this.info, this.raw);

  final String path;
  final VideoInfo info;
  final Map<String, Object?> raw;

  double get startTime =>
      double.tryParse('${(raw['format'] as Map?)?['start_time']}') ?? 0;
}

Future<Map<String, Source>?> _sources() async {
  final expected = {
    landscape: (w: 1920, h: 1080, fps: 60.0, seconds: 14.4, rotation: 0),
    portrait: (w: 1920, h: 1080, fps: 30.0, seconds: 10.2, rotation: 270),
    longVideo: (w: 1920, h: 1080, fps: -1.0, seconds: 145.0, rotation: -1),
    chinesePath: (w: 1920, h: 1080, fps: -1.0, seconds: 160.0, rotation: -1),
  };
  final result = <String, Source>{};
  for (final entry in expected.entries) {
    final path = entry.key;
    final want = entry.value;
    final VideoInfo info;
    try {
      info = await readVideoInfo(runner, path);
    } catch (e) {
      // 沒給讀取權限時會走到這裡（第 30 項）
      fail('11/30 讀原片資訊：$path', '$e');
      return null;
    }
    final rawResult = await runner.runFfprobe(_probeArgs(path));
    final trimmed = rawResult.output.trimLeft();
    if (trimmed.startsWith('{')) {
      pass('7 ffprobe 輸出沒有混到警告：$path');
    } else {
      final head = trimmed.length > 300 ? trimmed.substring(0, 300) : trimmed;
      fail('7 ffprobe 輸出沒有混到警告：$path', '開頭：$head');
    }
    final raw = jsonDecode(rawResult.output) as Map<String, Object?>;
    final source = Source(path, info, raw);
    result[path] = source;

    final summary = _describeInfo(info);
    final problems = <String>[];
    if (info.codedWidth != want.w || info.codedHeight != want.h) {
      problems.add('解析度不是 ${want.w}×${want.h}');
    }
    if (want.fps > 0 && (info.fps - want.fps).abs() > 1) {
      problems.add('幀率不是約 ${want.fps}');
    }
    if ((info.videoSeconds - want.seconds).abs() > 1) {
      problems.add('長度不是約 ${want.seconds} 秒');
    }
    if (want.rotation >= 0 && info.rotation != want.rotation) {
      problems.add('旋轉不是 ${want.rotation}');
    }
    if (problems.isEmpty) {
      pass('11/12/14 原片資訊跟文件相符：$path', summary);
    } else {
      fail('11/12/14 原片資訊跟文件相符：$path', '$summary\n$problems');
    }
    note('13 原片起始時間：$path', 'format.start_time = ${source.startTime}');
  }
  return result;
}

List<String> _probeArgs(String path) => [
  '-v',
  'error',
  '-print_format',
  'json',
  '-show_streams',
  '-show_format',
  path,
];

String _describeInfo(VideoInfo i) =>
    '檔案寬高 ${i.codedWidth}×${i.codedHeight}，旋轉 ${i.rotation}，'
    '顯示 ${i.displayWidth}×${i.displayHeight}，幀率 ${i.fps.toStringAsFixed(3)}，'
    '長度 ${i.videoSeconds} 秒（${i.lengthInFrames} 格），'
    '位元率 ${i.bitrate}，聲音 ${i.hasAudio}';

// ---------------------------------------------------------------------------
// 5、6、9、26. 執行器本身

Future<void> _runnerBasics(String base) async {
  // 6. 失敗時錯誤訊息完整
  final missing = await runner.startFfmpeg([
    '-i',
    '$_root/no_such_file_cutlog.mp4',
    '-f',
    'null',
    '-',
  ]).result;
  if (!missing.success &&
      !missing.cancelled &&
      missing.output.contains('No such file')) {
    pass('5/6 失敗回傳碼與完整錯誤', '回傳碼 ${missing.returnCode}\n${missing.output}');
  } else {
    fail(
      '5/6 失敗回傳碼與完整錯誤',
      '回傳碼 ${missing.returnCode}，success=${missing.success}，'
          'cancelled=${missing.cancelled}\n${missing.output}',
    );
  }

  // 26. -n 拒絕覆蓋
  final existing = File('$base/existing.mp4')..writeAsStringSync('precious');
  final args = buildExportArguments(
    const Clip(file: landscape, start: 0, end: 60),
    videoLength: 864,
    bitrate: 8000000,
    outputPath: existing.path,
  );
  final refused = await runner.startFfmpeg(args).result;
  final unchanged = existing.readAsStringSync() == 'precious';
  if (!refused.success && unchanged) {
    pass(
      '26 -n 拒絕覆蓋，原檔不變',
      '回傳碼 ${refused.returnCode}\n${_tail(refused.output)}',
    );
  } else {
    fail(
      '26 -n 拒絕覆蓋，原檔不變',
      'success=${refused.success}，原檔不變=$unchanged\n${refused.output}',
    );
  }
  existing.deleteSync();

  // 5/9. 直接取消：回傳碼要是「取消」
  final cancelOut = '$base/cancel_direct.mp4';
  final job = runner.startFfmpeg(
    buildExportArguments(
      const Clip(file: longVideo, start: 0, end: 60 * 120),
      videoLength: 60 * 140,
      bitrate: 8000000,
      outputPath: cancelOut,
    ),
  );
  await Future<void>.delayed(const Duration(seconds: 2));
  await job.cancel();
  final cancelled = await job.result;
  if (cancelled.cancelled && !cancelled.success) {
    pass('5/9 跑到一半取消：回傳碼是取消', '回傳碼 ${cancelled.returnCode}');
  } else {
    fail(
      '5/9 跑到一半取消：回傳碼是取消',
      '回傳碼 ${cancelled.returnCode}，success=${cancelled.success}\n'
          '${_tail(cancelled.output)}',
    );
  }
  await job.cancel(); // 重複取消
  pass('9 重複取消不當掉');
  final f = File(cancelOut);
  if (f.existsSync()) f.deleteSync();

  // 9. 已結束才取消
  final quick = runner.startFfmpeg([
    '-i',
    landscape,
    '-t',
    '0.1',
    '-f',
    'null',
    '-',
  ]);
  final quickResult = await quick.result;
  await quick.cancel();
  if (quickResult.success) {
    pass('9 已結束才取消不當掉');
  } else {
    fail('9 已結束才取消不當掉', quickResult.output);
  }
}

String _tail(String text, [int lines = 15]) {
  final all = text.trimRight().split('\n');
  return all.length <= lines
      ? all.join('\n')
      : '…\n${all.sublist(all.length - lines).join('\n')}';
}

// ---------------------------------------------------------------------------
// 1～4、8、14～24、27、32. 匯出

/// 把硬體編碼器換成不存在的名字，讓「硬體失敗 → 改用 x264」真的發生（第 24 項）。
class BrokenHardwareRunner implements MediaRunner {
  BrokenHardwareRunner(this.inner);

  final MediaRunner inner;

  @override
  FfmpegJob startFfmpeg(List<String> arguments) => inner.startFfmpeg([
    for (final a in arguments)
      a == 'h264_mediacodec' ? 'h264_cutlog_no_such_encoder' : a,
  ]);

  @override
  Future<MediaResult> runFfprobe(List<String> arguments) =>
      inner.runFfprobe(arguments);
}

class ExportCase {
  const ExportCase(
    this.name,
    this.source,
    this.start,
    this.end, {
    this.fromEnd = false,
    this.recordOnly = false,
    this.fileName,
  });

  final String name;
  final String source;
  final int start;
  final int end;

  /// start、end 是「從影片結尾往回數」的格數。
  final bool fromEnd;

  /// 不知道正確結果，只記錄（第 20 項）。
  final bool recordOnly;
  final String? fileName;
}

const exportCases = [
  ExportCase(
    '15/8 橫拍 60fps 第 2～10 秒（檔名有中文空格引號）',
    landscape,
    120,
    600,
    fileName: '測試 "引號" 15.mp4',
  ),
  ExportCase('16 直拍 30fps 第 1～6 秒', portrait, 60, 360),
  ExportCase('17 長片 70.5～75.5 秒（不在關鍵格上）', longVideo, 4230, 4530),
  ExportCase('18 從第 0 格開始', landscape, 0, 300),
  ExportCase('19 剪到最後一格', landscape, 300, 0, fromEnd: true),
  ExportCase('14 中文路徑原片 30～40 秒', chinesePath, 1800, 2400),
  ExportCase('20 30fps 只剪 1 格', portrait, 300, 301, recordOnly: true),
];

Future<void> _exports(String base, Map<String, Source> sources) async {
  for (final c in exportCases) {
    for (final broken in [false, true]) {
      await _exportOne(base, sources[c.source]!, c, brokenHardware: broken);
    }
  }
}

Future<void> _exportOne(
  String base,
  Source source,
  ExportCase c, {
  required bool brokenHardware,
}) async {
  final length = source.info.lengthInFrames;
  final clip = c.fromEnd
      ? Clip(file: source.path, start: length - c.start, end: length - c.end)
      : Clip(file: source.path, start: c.start, end: c.end);
  final label = '${c.name}［${brokenHardware ? '硬體故意失敗→x264' : '硬體'}］';
  final fileName =
      '${brokenHardware ? 'x264_' : 'hw_'}${c.fileName ?? '${c.name.split(' ').first.replaceAll('/', '_')}.mp4'}';
  final exporter = Exporter(
    brokenHardware ? BrokenHardwareRunner(runner) : runner,
  );

  final watch = Stopwatch()..start();
  final ExportResult result;
  try {
    result = await exporter.export(
      clip,
      baseDirectory: base,
      fileName: fileName,
    );
  } catch (e) {
    final message = '剪點 ${clip.start}～${clip.end} 格，耗時 ${watch.elapsed}\n$e';
    c.recordOnly ? note(label, '匯出失敗（記錄）\n$message') : fail(label, message);
    return;
  }
  watch.stop();
  note('32 匯出時間 $label', '${watch.elapsedMilliseconds} ms');

  final expectedEncoder = brokenHardware ? Encoder.software : Encoder.hardware;
  if (result.encoderUsed != expectedEncoder) {
    fail(
      '$label 用的編碼器',
      '預期 $expectedEncoder，實際 ${result.encoderUsed}\n'
          '硬體失敗原因：\n${result.hardwareFailure}',
    );
  }
  if (brokenHardware) {
    final reason = result.hardwareFailure ?? '';
    if (reason.contains('h264_cutlog_no_such_encoder') ||
        reason.contains('Unknown encoder')) {
      pass('24 $label：附上真的硬體錯誤', _tail(reason, 8));
    } else {
      fail('24 $label：附上真的硬體錯誤', reason);
    }
  }
  await _checkOutput(
    label,
    source,
    clip,
    result,
    brokenHardware: brokenHardware,
  );
}

Future<void> _checkOutput(
  String label,
  Source source,
  Clip clip,
  ExportResult result, {
  required bool brokenHardware,
}) async {
  final out = result.outputPath;
  final tmp = Exporter.tempPathFor(out);
  final problems = <String>[];
  final lines = <String>[];

  // 27. 改名
  if (!File(out).existsSync()) problems.add('正式檔不存在');
  if (File(tmp).existsSync()) problems.add('暫存檔還在');

  // 1. 輸出檔讀得到完整資訊（含位元率）
  final VideoInfo info;
  try {
    info = await readVideoInfo(runner, out);
  } catch (e) {
    fail('1 $label：輸出檔資訊', '$e');
    return;
  }
  lines.add('輸出：${_describeInfo(info)}');

  // 2. 長度
  final expected = frameToSeconds(clip.end - clip.start);
  final diffFrames = (info.videoSeconds - expected) * source.info.fps;
  lines.add(
    '長度：預期 $expected 秒，實際 ${info.videoSeconds} 秒，'
    '差 ${diffFrames.toStringAsFixed(2)} 格（原片格）',
  );
  // 跟 Exporter 一樣允許差 2 格；0.001 格是給 ffprobe 只印到小數點後 6 位的誤差
  if (diffFrames.abs() > 2.001) problems.add('長度差超過 2 格');

  // 15/16. 解析度、方向
  if (info.displayWidth != source.info.displayWidth ||
      info.displayHeight != source.info.displayHeight) {
    problems.add('顯示寬高跟原片不同');
  }

  // 3. 幀率
  lines.add('幀率：原片 ${source.info.fps}，輸出 ${info.fps}');
  if ((info.fps - source.info.fps).abs() > 0.5) problems.add('幀率差超過 0.5');

  // yuv420p、聲音、起始時間、GPS
  final raw = jsonDecode(
    (await runner.runFfprobe(_probeArgs(out))).output,
  ) as Map<String, Object?>;
  final streams = (raw['streams'] as List).cast<Map<String, Object?>>();
  final video = streams.firstWhere((s) => s['codec_type'] == 'video');
  final audio = streams.where((s) => s['codec_type'] == 'audio').firstOrNull;
  if (video['pix_fmt'] != 'yuv420p') {
    problems.add('pix_fmt 是 ${video['pix_fmt']}');
  }
  lines.add('pix_fmt：${video['pix_fmt']}，codec：${video['codec_name']}');

  final videoStart = double.tryParse('${video['start_time']}') ?? double.nan;
  lines.add('影像起始 $videoStart 秒');
  if (!(videoStart.abs() <= 0.05)) problems.add('影像不是從 0 秒開始');
  if (source.info.hasAudio) {
    if (audio == null) {
      problems.add('音軌不見了');
    } else {
      final audioStart =
          double.tryParse('${audio['start_time']}') ?? double.nan;
      final audioSeconds =
          double.tryParse('${audio['duration']}') ?? double.nan;
      final gap = (audioSeconds - info.videoSeconds).abs();
      lines.add('聲音起始 $audioStart 秒，長度 $audioSeconds 秒，跟畫面差 $gap 秒');
      if (!(audioStart.abs() <= 0.05)) problems.add('聲音不是從 0 秒開始');
      if (!(gap <= 0.1)) problems.add('聲音和畫面長度差超過 0.1 秒');
    }
  }

  // 22. 位元率（只記錄）
  if (!brokenHardware) {
    final ratio = info.bitrate / source.info.bitrate;
    note(
      '22 位元率 $label',
      '原片 ${source.info.bitrate}，輸出 ${info.bitrate}，'
          '比例 ${ratio.toStringAsFixed(3)}',
    );
  }

  // 23. GPS（只記錄）
  String tags(Map<String, Object?> m) =>
      '${(m['format'] as Map?)?['tags'] ?? {}}';
  note('23 GPS／中繼資料 $label', '原片：${tags(source.raw)}\n輸出：${tags(raw)}');

  // 4. 剪的位置
  final position = await _positionCheck(source, clip, out);
  lines.add(position.detail);
  if (position.ok == false) problems.add('剪的位置可能不對');

  final detail = lines.join('\n');
  if (problems.isEmpty) {
    pass('$label：輸出檔驗證', detail);
  } else {
    fail('$label：輸出檔驗證', '$problems\n$detail');
  }
}

/// 輸出第一張畫面跟原片「剪點、前 0.5 秒、後 0.5 秒」比 SSIM，剪點那張應該最像。
/// ok 是 null 代表驗不了（例如 ssim 濾鏡不存在）。
Future<({bool? ok, String detail})> _positionCheck(
  Source source,
  Clip clip,
  String out,
) async {
  final start = frameToSeconds(clip.start);
  final offsets = [0.0, if (start >= 0.5) -0.5, 0.5];
  final scores = <double, double>{};
  for (final offset in offsets) {
    final at = source.startTime + start + offset;
    final filter =
        '[0:v]trim=start=$at,setpts=PTS-STARTPTS,trim=end_frame=1,format=yuv420p[a];'
        '[1:v]trim=end_frame=1,setpts=PTS-STARTPTS,format=yuv420p[b];'
        '[a][b]ssim';
    final r = await runner.startFfmpeg([
      '-i',
      source.path,
      '-i',
      out,
      '-filter_complex',
      filter,
      '-f',
      'null',
      '-',
    ]).result;
    final match = RegExp(r'All:([0-9.]+)').allMatches(r.output).lastOrNull;
    if (!r.success || match == null) {
      return (ok: null, detail: '位置驗不了（offset $offset）：\n${_tail(r.output)}');
    }
    scores[offset] = double.parse(match.group(1)!);
  }
  final best = scores.entries.reduce((a, b) => a.value >= b.value ? a : b);
  final ok = best.key == 0.0 && scores[0.0]! >= 0.8;
  return (ok: ok, detail: '位置 SSIM（偏移秒數: 分數）：$scores');
}

// ---------------------------------------------------------------------------
// 9、25. 用 Exporter 取消

Future<void> _cancels(String base, Map<String, Source> sources) async {
  final long = sources[longVideo]!;
  final clip = Clip(file: longVideo, start: 0, end: 60 * 120);

  // 跑到一半取消
  final exporter = Exporter(runner);
  final future = exporter.export(
    clip,
    baseDirectory: base,
    fileName: 'cancel_mid.mp4',
  );
  await Future<void>.delayed(const Duration(seconds: 3));
  final watch = Stopwatch()..start();
  await exporter.cancel();
  await _expectCancelled('25 匯出到一半取消', future, base, 'cancel_mid.mp4', watch);

  // 剛開始就取消（還在讀原片資訊）
  final exporter2 = Exporter(runner);
  final future2 = exporter2.export(
    clip,
    baseDirectory: base,
    fileName: 'cancel_early.mp4',
  );
  final watch2 = Stopwatch()..start();
  await exporter2.cancel();
  await _expectCancelled('9 剛開始就取消', future2, base, 'cancel_early.mp4', watch2);

  // 已結束才取消、重複取消
  final exporter3 = Exporter(runner);
  final short = Clip(file: longVideo, start: 0, end: 60);
  await exporter3.export(
    short,
    baseDirectory: base,
    fileName: 'cancel_after.mp4',
  );
  await exporter3.cancel();
  await exporter3.cancel();
  if (File('$base/cutlog/cancel_after.mp4').existsSync()) {
    pass('9 匯出完成後才取消：檔案保留、不當掉');
  } else {
    fail('9 匯出完成後才取消：檔案保留、不當掉', '檔案不見了');
  }
  log('INFO 長片位元率 ${long.info.bitrate}');
}

Future<void> _expectCancelled(
  String name,
  Future<ExportResult> future,
  String base,
  String fileName,
  Stopwatch watch,
) async {
  try {
    await future;
    fail(name, '沒有被取消，匯出完成了');
  } on ExportCancelledException {
    final tmp = File(Exporter.tempPathFor('$base/cutlog/$fileName'));
    final out = File('$base/cutlog/$fileName');
    if (!tmp.existsSync() && !out.existsSync()) {
      pass(name, '取消到結束 ${watch.elapsedMilliseconds} ms，暫存檔已刪');
    } else {
      fail(name, '暫存檔還在=${tmp.existsSync()}，正式檔存在=${out.existsSync()}');
    }
  } catch (e) {
    fail(name, '丟的不是取消：$e');
  }
}

// ---------------------------------------------------------------------------
// 10、31. 連續匯出

Future<void> _consecutive(String base, Map<String, Source> sources) async {
  final exporter = Exporter(runner);
  final times = <int>[];
  for (var i = 1; i <= 10; i++) {
    final watch = Stopwatch()..start();
    try {
      await exporter.export(
        const Clip(file: landscape, start: 0, end: 60),
        baseDirectory: base,
        fileName: 'repeat_$i.mp4',
      );
    } catch (e) {
      fail('10/31 連續匯出第 $i 次', '$e');
      return;
    }
    times.add(watch.elapsedMilliseconds);
  }
  pass('10/31 同一個 Exporter 連續匯出 10 次', '每次耗時 ms：$times');
}

// ---------------------------------------------------------------------------
// 28. 給 adb 強制關掉的時間窗

Future<void> _killWindow(String base, Map<String, Source> sources) async {
  log('KILL_WINDOW_START（現在可以用 adb 強制關掉 app）');
  final exporter = Exporter(BrokenHardwareRunner(runner)); // x264 比較慢，時間窗比較長
  try {
    await exporter.export(
      Clip(
        file: longVideo,
        start: 0,
        end: sources[longVideo]!.info.lengthInFrames,
      ),
      baseDirectory: base,
      fileName: 'kill_me.mp4',
    );
    log('INFO 時間窗結束，沒有被關掉（第 28 項這次沒驗到）');
  } catch (e) {
    log('INFO 時間窗的匯出失敗：$e');
  }
}

// ---------------------------------------------------------------------------
// P1～P6. 存進相簿（P7 由使用者打開相簿 app 看）

const galleryDir = '$_root/Pictures/cutlog';
const killName = 'cutlog_kill_save.mp4';

/// 相簿資料夾裡目前的檔案：路徑 → 大小。
Map<String, int> _galleryFiles() {
  final dir = Directory(galleryDir);
  if (!dir.existsSync()) return {};
  return {
    for (final f in dir.listSync().whereType<File>()) f.path: f.lengthSync(),
  };
}

Future<void> _gallery(String base) async {
  final exportDir = '$base/cutlog';
  final saver = GallerySaver(GalGalleryWriter(), exportDirectory: exportDir);

  // 上次在 P6 被強制關掉：這次啟動只回報結果
  final killed = File('$exportDir/$killName');
  if (killed.existsSync()) {
    final unsaved = await GallerySaver.listUnsaved(Directory(exportDir));
    final left = _galleryFiles().entries
        .where((e) => e.key.contains('cutlog_kill_save'))
        .toList();
    note(
      'P6 存到一半強制關掉',
      'app 那份大小 ${killed.lengthSync()}\n'
          '還沒進相簿的清單：$unsaved\n'
          '相簿資料夾裡看得到的殘留：$left',
    );
    killed.deleteSync();
    return;
  }

  if (Directory(exportDir).existsSync()) {
    Directory(exportDir).deleteSync(recursive: true);
  }
  Directory(exportDir).createSync(recursive: true);
  if (!p6Only) await _galleryBasics(base, saver);

  // P6. 放一個很大的假檔案，讓寫入久一點，給 adb 強制關掉的時間
  final big = await killed.open(mode: FileMode.write);
  final chunk = List<int>.filled(1024 * 1024, 1);
  for (var i = 0; i < killFileMegabytes; i++) {
    await big.writeFrom(chunk);
  }
  await big.close();
  log('KILL_SAVE_START（現在用 adb 強制關掉 app）');
  final watch = Stopwatch()..start();
  await saver.save(killed.path);
  log('INFO 沒有被關掉，寫入花了 ${watch.elapsedMilliseconds} ms（P6 這次沒驗到）');
}

// P1～P5
Future<void> _galleryBasics(String base, GallerySaver saver) async {
  final exportDir = saver.exportDirectory;
  final run = DateTime.now().millisecondsSinceEpoch;
  final exporter = Exporter(runner);

  Future<ExportResult> exportShort(String source, String name) =>
      exporter.export(
        Clip(file: source, start: 60, end: 300),
        baseDirectory: base,
        fileName: name,
      );

  // P1～P3. 直拍、橫拍
  for (final (label, source) in [('橫拍', landscape), ('直拍', portrait)]) {
    final result = await exportShort(source, 'cutlog_${run}_$label.mp4');
    await _saveAndCheck('P1～P3 $label', saver, result.outputPath);
  }

  // P4. 同名存兩次
  final sameName = 'cutlog_${run}_same.mp4';
  final first = await exportShort(landscape, sameName);
  await _saveAndCheck('P4 同名第 1 次', saver, first.outputPath);
  final second = await exportShort(portrait, sameName);
  await _saveAndCheck('P4 同名第 2 次', saver, second.outputPath);

  // P5. 連續 10 支
  final before = _galleryFiles().length;
  for (var i = 1; i <= 10; i++) {
    final result = await exporter.export(
      const Clip(file: landscape, start: 0, end: 60),
      baseDirectory: base,
      fileName: 'cutlog_${run}_repeat_$i.mp4',
    );
    await saver.save(result.outputPath);
  }
  final added = _galleryFiles().length - before;
  final unsaved = await GallerySaver.listUnsaved(Directory(exportDir));
  if (added == 10 && unsaved.isEmpty) {
    pass('P5 連續存 10 支', '相簿多了 $added 支');
  } else {
    fail('P5 連續存 10 支', '相簿多了 $added 支，app 裡剩下：$unsaved');
  }
}

/// 存進相簿，檢查相簿那份跟 app 那份一樣、app 那份已刪。
Future<void> _saveAndCheck(
  String label,
  GallerySaver saver,
  String path,
) async {
  final info = await readVideoInfo(runner, path);
  final size = File(path).lengthSync();
  final before = _galleryFiles();

  final GallerySaveResult result;
  try {
    result = await saver.save(path);
  } catch (e) {
    fail('$label：存進相簿', '$e');
    return;
  }

  final after = _galleryFiles();
  final added = after.keys.where((k) => !before.containsKey(k)).toList();
  final problems = <String>[
    if (added.length != 1) '相簿應該多 1 支，實際多 ${added.length} 支',
    if (before.entries.any((e) => after[e.key] != e.value)) '原有的相簿檔案被改動',
    if (File(path).existsSync()) 'app 那份還在',
    if (result.deleteFailure != null) result.deleteFailure!,
  ];
  var detail = 'app 那份：大小 $size，${_describeInfo(info)}';
  if (added.length == 1) {
    final copy = await readVideoInfo(runner, added.single);
    detail +=
        '\n相簿那份：${added.single}，大小 ${after[added.single]}，'
        '${_describeInfo(copy)}';
    if (after[added.single] != size) problems.add('大小不一樣');
    if (copy.videoSeconds != info.videoSeconds ||
        copy.displayWidth != info.displayWidth ||
        copy.displayHeight != info.displayHeight ||
        copy.rotation != info.rotation) {
      problems.add('長度、解析度或旋轉不一樣');
    }
  }
  if (problems.isEmpty) {
    pass('$label：存進相簿', detail);
  } else {
    fail('$label：存進相簿', '$problems\n$detail');
  }
}
