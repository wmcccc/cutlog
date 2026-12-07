// 手機上的整合測試入口（不進正式 app）。
// 打包：flutter build apk --release --target device_test/main.dart
// 只測存相簿：再加 --dart-define=GALLERY_ONLY=true
// 只測 P6（存到一半被關掉）：再加 --dart-define=P6_ONLY=true
// 只測速度和切到背景（P15、P16）：再加 --dart-define=SPEED_ONLY=true
// 只測空間不足（P14，要先把手機塞到只剩約 100MB）：--dart-define=SPACE_ONLY=true
// 相簿做法：預設方法 1（gal）；方法 2 再加 --dart-define=GALLERY_METHOD=mediastore
// 方法 3（FFmpeg 直接寫進 Movies/）：--dart-define=METHOD3_ONLY=true，
// 再用 --dart-define=M3_PHASE=main／kill／foreign／reinstall／manual 選階段（預設 main）。
// 編號 ①～㉝ 見 specs/01-skeleton.md 的 R1。CHECK 開頭的行：這時用 adb 查 MediaStore。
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
const speedOnly = bool.fromEnvironment('SPEED_ONLY');
const spaceOnly = bool.fromEnvironment('SPACE_ONLY');
const method3Only = bool.fromEnvironment('METHOD3_ONLY');
const m3Phase = String.fromEnvironment('M3_PHASE', defaultValue: 'main');
const galleryMethod = String.fromEnvironment(
  'GALLERY_METHOD',
  defaultValue: 'gal',
);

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
    if (method3Only) {
      await _method3(base);
      return;
    }
    if (galleryOnly || p6Only || speedOnly || spaceOnly) {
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
// P1～P19. 存進相簿（P7～P10 由使用者打開相簿 app 看，P11 用 adb 查）

const useMediaStore = galleryMethod == 'mediastore';

/// gal 存到 Pictures/，自己寫的做法存到 Movies/。
const galleryDir = '$_root/${useMediaStore ? 'Movies' : 'Pictures'}/cutlog';

/// P13 用：先用 adb 在 Movies/ 放一個同名「檔案」，讓資料夾建不出來。
const blockedAlbum = 'cutlogblock';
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
  if (galleryMethod != 'gal' && galleryMethod != 'mediastore') {
    fail('相簿做法', '不認得的 GALLERY_METHOD：$galleryMethod');
    return;
  }
  log('INFO 相簿做法 $galleryMethod，資料夾 $galleryDir');
  log('INFO 開始前資料夾存在=${Directory(galleryDir).existsSync()}（P12）');
  final exportDir = '$base/cutlog';
  final writer = useMediaStore ? MediaStoreGalleryWriter() : GalGalleryWriter();
  final saver = GallerySaver(writer, exportDirectory: exportDir);

  // 上次在 P6 被強制關掉：這次啟動只回報和清理
  final killed = File('$exportDir/$killName');
  if (killed.existsSync()) {
    await _afterKill(saver, killed);
    return;
  }

  // 模擬正式 app 的啟動清理
  if (writer is MediaStoreGalleryWriter) {
    final before = _galleryFiles();
    final removed = await writer.removeLeftovers();
    final after = _galleryFiles();
    note(
      '啟動清理',
      '清掉 $removed 個\n清理前少掉的檔案：'
          '${before.keys.where((k) => !after.containsKey(k)).toList()}',
    );
  }

  if (Directory(exportDir).existsSync()) {
    Directory(exportDir).deleteSync(recursive: true);
  }
  Directory(exportDir).createSync(recursive: true);

  if (spaceOnly) {
    await _noSpace(saver);
    return;
  }
  if (speedOnly) {
    await _speed(saver);
    return;
  }
  if (!p6Only) {
    await _galleryBasics(base, saver);
    await _sameNameMany(saver);
    await _oddNames(saver);
    if (writer is MediaStoreGalleryWriter) await _nativeCases(base, writer);
    return;
  }

  // P6. 放一個很大的假檔案，讓寫入久一點，給 adb 強制關掉的時間
  await _fakeFile(killed.path, killFileMegabytes);
  log('KILL_SAVE_START（現在用 adb 強制關掉 app）');
  final watch = Stopwatch()..start();
  await saver.save(killed.path);
  log('INFO 沒有被關掉，寫入花了 ${watch.elapsedMilliseconds} ms（P6 這次沒驗到）');
}

/// 假影片：內容不是真的影片，只用來測寫入。
Future<void> _fakeFile(String path, int megabytes) async {
  final file = await File(path).open(mode: FileMode.write);
  final chunk = List<int>.filled(1024 * 1024, 1);
  for (var i = 0; i < megabytes; i++) {
    await file.writeFrom(chunk);
  }
  await file.close();
}

/// P6、P6b：看半成品、（方法 2）清掉、再用同一個檔名存一次。
Future<void> _afterKill(GallerySaver saver, File killed) async {
  List<MapEntry<String, int>> leftovers() => _galleryFiles().entries
      .where((e) => e.key.contains('cutlog_kill_save'))
      .toList();

  final unsaved = await GallerySaver.listUnsaved(
    Directory(saver.exportDirectory),
  );
  note(
    'P6 存到一半強制關掉',
    'app 那份大小 ${killed.lengthSync()}\n'
        '還沒進相簿的清單：$unsaved\n'
        '相簿資料夾裡的殘留（含隱藏的 .pending-）：${leftovers()}',
  );

  final writer = saver.writer;
  if (writer is MediaStoreGalleryWriter) {
    final before = _galleryFiles();
    try {
      final removed = await writer.removeLeftovers();
      final after = _galleryFiles();
      final gone = before.keys.where((k) => !after.containsKey(k)).toList();
      final detail = '回傳清掉 $removed 個\n少掉的檔案：$gone\n還剩的殘留：${leftovers()}';
      if (removed > 0 &&
          leftovers().isEmpty &&
          gone.every((p) => p.contains('cutlog_kill_save'))) {
        pass('P6 啟動清理只清掉半成品', detail);
      } else {
        fail('P6 啟動清理只清掉半成品', detail);
      }
    } catch (e) {
      fail('P6 啟動清理', '$e');
    }
  }

  await _fakeFile(killed.path, 1);
  try {
    final result = await saver.save(killed.path);
    note('P6b 之後存同一個檔名', '成功，位置 ${result.location}\n資料夾裡：${leftovers()}');
  } catch (e) {
    note('P6b 之後存同一個檔名', '失敗：$e\n資料夾裡：${leftovers()}');
    killed.deleteSync();
  }
}

/// 存一次假檔案，記下結果、耗時、相簿多了什麼；app 那份最後一定不留。
Future<void> _trySave(String label, GallerySaver saver, String path) async {
  final before = _galleryFiles();
  final watch = Stopwatch()..start();
  String outcome;
  try {
    final result = await saver.save(path);
    outcome = '成功，位置 ${result.location}';
  } catch (e) {
    outcome = '失敗：$e';
  }
  final ms = watch.elapsedMilliseconds;
  final added = _galleryFiles().entries
      .where((e) => !before.containsKey(e.key))
      .toList();
  final kept = File(path).existsSync();
  note(label, '$outcome\n耗時 $ms ms\n相簿多了：$added\napp 那份還在=$kept');
  if (kept) File(path).deleteSync();
}

// P14
Future<void> _noSpace(GallerySaver saver) async {
  final path = '${saver.exportDirectory}/cutlog_nospace.mp4';
  // 手機塞滿後就做不出假檔案了，所以先做好，再留時間給人塞滿
  await _fakeFile(path, 300);
  log('SPACE_WAIT（現在用 adb 把手機塞滿，60 秒後開始存）');
  await Future<void>.delayed(const Duration(seconds: 60));
  await _trySave('P14 空間不足', saver, path);
}

// P15、P16
Future<void> _speed(GallerySaver saver) async {
  for (final megabytes in [800, 4096]) {
    final path = '${saver.exportDirectory}/cutlog_speed_$megabytes.mp4';
    await _fakeFile(path, megabytes);
    final before = _galleryFiles();
    log('SPEED_START $megabytes MB（4096 那次可以按 Home 或關螢幕測 P15）');
    await _trySave('P15、P16 $megabytes MB', saver, path);
    for (final added in _galleryFiles().keys) {
      if (!before.containsKey(added)) File(added).deleteSync();
    }
  }
}

// P4b. 同一個檔名存 35 次
Future<void> _sameNameMany(GallerySaver saver) async {
  final name = 'cutlog_${DateTime.now().millisecondsSinceEpoch}_many.mp4';
  final path = '${saver.exportDirectory}/$name';
  final before = _galleryFiles().length;
  final failures = <String>[];
  final locations = <String?>[];
  for (var i = 1; i <= 35; i++) {
    await _fakeFile(path, 1);
    try {
      locations.add((await saver.save(path)).location);
    } catch (e) {
      failures.add('第 $i 次：$e');
      File(path).deleteSync();
    }
  }
  note(
    'P4b 同名存 35 次',
    '失敗 ${failures.length} 次，相簿多了 ${_galleryFiles().length - before} 支\n'
        '最後幾個位置：${locations.reversed.take(3).toList()}\n'
        '第一個失敗：${failures.firstOrNull}',
  );
}

// P17～P19. 怪檔名
Future<void> _oddNames(GallerySaver saver) async {
  final run = DateTime.now().millisecondsSinceEpoch;
  final names = {
    'P17 點開頭': '.cutlog_$run.mp4',
    // 83 個中文字 = 249 位元組，加 .mp4 是 253（檔案系統上限 255）
    'P18 很長的中文檔名': '${'長' * 83}.mp4',
    'P19 特殊符號': 'cutlog_${run}_a:b?c*d"e.mp4',
  };
  for (final MapEntry(key: label, value: name) in names.entries) {
    final path = '${saver.exportDirectory}/$name';
    try {
      await _fakeFile(path, 1);
    } on FileSystemException catch (e) {
      note(label, 'app 裡就建不出這個檔名：$e');
      continue;
    }
    await _trySave(label, saver, path);
  }
}

/// 只有方法 2 的原生程式情境。直接呼叫 writer，繞過 GallerySaver 的檢查和鎖。
Future<void> _nativeCases(String base, MediaStoreGalleryWriter writer) async {
  final dir = '$base/native';
  Directory(dir).createSync(recursive: true);
  final run = DateTime.now().millisecondsSinceEpoch;

  // N1. 原檔不存在：要丟錯誤，相簿不能多東西
  var before = _galleryFiles();
  try {
    await writer.putVideo('$dir/cutlog_${run}_gone.mp4', album: 'cutlog');
    fail('N1 原檔不存在', '沒有丟錯誤');
  } catch (e) {
    final added = _galleryFiles().keys.where((k) => !before.containsKey(k));
    if (added.isEmpty) {
      pass('N1 原檔不存在', '$e');
    } else {
      fail('N1 原檔不存在', '相簿多了 ${added.toList()}\n$e');
    }
  }

  // N8、N9. 寫大檔的同時：再存一支、再清半成品，三件事都要正常
  final big = '$dir/cutlog_${run}_big.mp4';
  final small = '$dir/cutlog_${run}_small.mp4';
  await _fakeFile(big, 800);
  await _fakeFile(small, 1);
  before = _galleryFiles();
  var frames = 0;
  final ticker = Timer.periodic(
    const Duration(milliseconds: 16),
    (_) => frames++,
  );
  final watch = Stopwatch()..start();
  try {
    final results = await Future.wait<Object?>([
      writer.putVideo(big, album: 'cutlog'),
      writer.putVideo(small, album: 'cutlog'),
      writer.removeLeftovers(),
    ]);
    final added = {
      for (final e in _galleryFiles().entries)
        if (!before.containsKey(e.key)) e.key: e.value,
    };
    final detail =
        '回傳：$results\n相簿多了：$added\n'
        '耗時 ${watch.elapsedMilliseconds} ms，期間計時器跳了 $frames 次';
    if (added.length == 2 &&
        added.values.contains(800 * 1024 * 1024) &&
        added.values.contains(1024 * 1024) &&
        results.last == 0) {
      pass('N8、N9 同時存兩支加清理', detail);
    } else {
      fail('N8、N9 同時存兩支加清理', detail);
    }
    for (final path in added.keys) {
      if (added[path]! > 100 * 1024 * 1024) File(path).deleteSync();
    }
  } catch (e) {
    fail('N8、N9 同時存兩支加清理', '$e');
  } finally {
    ticker.cancel();
  }

  // P13. 相簿資料夾的位置被一個檔案占住
  if (File('$_root/Movies/$blockedAlbum').existsSync()) {
    try {
      final location = await writer.putVideo(small, album: blockedAlbum);
      note('P13 資料夾名稱被檔案占住', '存成功了，位置 $location');
    } catch (e) {
      note('P13 資料夾名稱被檔案占住', '失敗：$e');
    }
  } else {
    log('INFO P13 略過：沒有先用 adb 建 Movies/$blockedAlbum 這個檔案');
  }
  Directory(dir).deleteSync(recursive: true);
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
  // app 那份存完會刪掉，先留一份副本拿來逐位元組比對
  final reference = File('${File(path).parent.parent.path}/reference.bin');
  File(path).copySync(reference.path);
  final before = _galleryFiles();

  final GallerySaveResult result;
  try {
    result = await saver.save(path);
  } catch (e) {
    fail('$label：存進相簿', '$e');
    reference.deleteSync();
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
    if (!await _sameBytes(reference.path, added.single)) {
      problems.add('內容不是逐位元組相同');
    }
    if (useMediaStore && '$_root/${result.location}' != added.single) {
      problems.add('回傳的位置不對：${result.location}');
    }
    if (copy.videoSeconds != info.videoSeconds ||
        copy.displayWidth != info.displayWidth ||
        copy.displayHeight != info.displayHeight ||
        copy.rotation != info.rotation) {
      problems.add('長度、解析度或旋轉不一樣');
    }
  }
  reference.deleteSync();
  if (problems.isEmpty) {
    pass('$label：存進相簿', detail);
  } else {
    fail('$label：存進相簿', '$problems\n$detail');
  }
}

Future<bool> _sameBytes(String a, String b) async {
  final first = await File(a).open();
  final second = await File(b).open();
  try {
    if (await first.length() != await second.length()) return false;
    while (true) {
      final x = await first.read(1024 * 1024);
      final y = await second.read(1024 * 1024);
      if (x.isEmpty && y.isEmpty) return true;
      if (x.length != y.length) return false;
      for (var i = 0; i < x.length; i++) {
        if (x[i] != y[i]) return false;
      }
    }
  } finally {
    await first.close();
    await second.close();
  }
}

// ---------------------------------------------------------------------------
// 方法 3：FFmpeg 直接輸出到 Movies/（①～㉝）

const m3Base = '$_root/Movies/cutlog-m3';
const m3Dir = '$m3Base/cutlog';

/// 先用 adb 放進 m3Dir 的「別人的檔案」，內容都是 [foreignContent]。
const foreignFinal = 'foreign_final.mp4';
const foreignRename = 'foreign_rename.mp4';
const foreignTmp = 'foreign_tmp.cutlog-tmp.mp4';
const foreignContent = 'precious';

const killExportName = 'm3_kill.mp4';
const reinstallTmp = 'm3_reinstall.cutlog-tmp.mp4';

/// m3Dir 裡目前的檔案：檔名 → 大小。讀不了就記下完整錯誤。
Map<String, int> _m3Files() {
  try {
    final dir = Directory(m3Dir);
    if (!dir.existsSync()) return {};
    return {
      for (final f in dir.listSync().whereType<File>())
        f.path.split('/').last: f.lengthSync(),
    };
  } on FileSystemException catch (e) {
    log('INFO 讀不了 $m3Dir：$e');
    return {};
  }
}

/// 停一下，讓電腦端用 adb 查 MediaStore。
Future<void> _check(String label, {int seconds = 5}) async {
  log('CHECK $label\n資料夾裡：${_m3Files()}');
  await Future<void>.delayed(Duration(seconds: seconds));
}

/// 這次多出來的檔案。
List<String> _addedSince(Map<String, int> before) =>
    _m3Files().keys.where((k) => !before.containsKey(k)).toList();

Future<Source> _loadSource(String path) async {
  final info = await readVideoInfo(runner, path);
  final raw = jsonDecode(
    (await runner.runFfprobe(_probeArgs(path))).output,
  ) as Map<String, Object?>;
  return Source(path, info, raw);
}

/// 原片複製一份到 app 暫存資料夾：關掉影片權限後（㉙）還有原片可以匯出。
Future<String> _cachedSource(String base) async {
  final cached = File('$base/m3_source.mp4');
  try {
    File(landscape).copySync(cached.path);
    log('INFO 原片已複製到 ${cached.path}');
  } on FileSystemException catch (e) {
    if (!cached.existsSync()) rethrow;
    log('INFO 讀不到原片，改用之前複製的那份：$e');
  }
  return cached.path;
}

Future<void> _method3(String base) async {
  log('INFO 方法 3，階段 $m3Phase，資料夾 $m3Dir');
  const phases = ['main', 'kill', 'foreign', 'reinstall', 'manual'];
  if (!phases.contains(m3Phase)) {
    fail('方法 3', '不認得的 M3_PHASE：$m3Phase');
    return;
  }
  if (!await _m3Prepare()) return;
  switch (m3Phase) {
    case 'main':
      await _m3Main(base);
    case 'kill':
      await _m3Kill();
    case 'foreign':
      await _m3Foreign(base);
    case 'reinstall':
      await _m3Reinstall(base);
    case 'manual':
      await _m3Manual();
  }
}

// ㉗ 建資料夾、① 寫不寫得進去
Future<bool> _m3Prepare() async {
  final existed = Directory(m3Base).existsSync();
  try {
    Directory(m3Base).createSync();
    final probe = File('$m3Base/m3_probe.mp4')..writeAsStringSync('ok');
    probe.deleteSync();
    pass('㉗① Movies/ 底下建資料夾、寫檔、刪檔', '開始前資料夾存在=$existed');
    return true;
  } on FileSystemException catch (e) {
    fail('㉗① Movies/ 底下建資料夾、寫檔、刪檔', '開始前資料夾存在=$existed\n$e');
    return false;
  }
}

/// 匯出一支到 m3Dir；失敗就記完整錯誤並回傳 null。
Future<ExportResult?> _m3Export(
  String label,
  Clip clip,
  String name, {
  MediaRunner? using,
}) async {
  try {
    return await Exporter(using ?? runner)
        .export(clip, baseDirectory: m3Base, fileName: name);
  } catch (e) {
    fail(label, '$e');
    return null;
  }
}

/// 預期匯出被拒絕（要有完整錯誤訊息、不能多出檔案）。
Future<void> _m3ExpectRefused(
  String label,
  Clip clip,
  String name, {
  MediaRunner? using,
}) async {
  final before = _m3Files();
  try {
    await Exporter(using ?? runner)
        .export(clip, baseDirectory: m3Base, fileName: name);
    fail(label, '沒有被拒絕，匯出成功了。多了：${_addedSince(before)}');
  } catch (e) {
    final added = _addedSince(before);
    if (added.isEmpty) {
      pass(label, '$e');
    } else {
      fail(label, '被拒絕但多了檔案：$added\n$e');
    }
  }
}

/// 不知道正確結果的檔名：記下成功或失敗、資料夾實際多了什麼。
Future<void> _m3TryName(String label, Clip clip, String name) async {
  final before = _m3Files();
  String outcome;
  try {
    final result = await Exporter(runner)
        .export(clip, baseDirectory: m3Base, fileName: name);
    final info = await readVideoInfo(runner, result.outputPath);
    outcome = '成功（${result.encoderUsed}）\n${_describeInfo(info)}';
  } catch (e) {
    outcome = '失敗：$e';
  }
  final added = _addedSince(before);
  note(label, '要的檔名：$name\n實際多了：$added\n$outcome');
  if (added.any((n) => n.endsWith(tempSuffix))) {
    fail('$label：不能留下暫存檔', '$added');
  }
  await _check(label);
}

/// 把 -t 改成 1 秒：FFmpeg 會成功，但長度驗證不過（㉒）。
class WrongLengthRunner implements MediaRunner {
  WrongLengthRunner(this.inner);

  final MediaRunner inner;

  @override
  FfmpegJob startFfmpeg(List<String> arguments) {
    final args = List<String>.of(arguments);
    args[args.indexOf('-t') + 1] = '1.000000';
    return inner.startFfmpeg(args);
  }

  @override
  Future<MediaResult> runFfprobe(List<String> arguments) =>
      inner.runFfprobe(arguments);
}

Future<void> _m3Main(String base) async {
  final run = DateTime.now().millisecondsSinceEpoch;
  final wide = await _loadSource(landscape);
  final tall = await _loadSource(portrait);
  final long = await _loadSource(longVideo);
  const short = Clip(file: landscape, start: 60, end: 360);
  final whole = Clip(file: longVideo, start: 0, end: 60 * 120);

  // ①②④⑧⑱⑲⑳ 橫拍、直拍
  for (final (label, source) in [('橫拍', wide), ('直拍', tall)]) {
    final clip = Clip(file: source.path, start: 60, end: 360);
    final result = await _m3Export('①⑧ $label', clip, 'm3_${run}_$label.mp4');
    if (result == null) continue;
    await _checkOutput(
      '①⑧ 方法 3 $label',
      source,
      clip,
      result,
      brokenHardware: false,
    );
    await _check('②④⑱⑲⑳ $label 寫完馬上', seconds: 10);
    await _check('②⑱ $label 寫完 10 秒', seconds: 50);
    await _check('②⑱ $label 寫完 1 分鐘');
  }

  // ③⑥㉒ 寫的過程中查相簿，再取消。用 x264，寫得比較久
  final cancelName = 'm3_${run}_cancel.mp4';
  final exporter = Exporter(BrokenHardwareRunner(runner));
  final future = exporter.export(
    whole,
    baseDirectory: m3Base,
    fileName: cancelName,
  );
  // 先掛上，避免匯出提早失敗時變成沒人接的錯誤
  future.ignore();
  await Future<void>.delayed(const Duration(seconds: 6));
  await _check('③ 寫到一半（暫存檔 a）');
  await _check('③ 寫到一半（暫存檔 b）');
  final watch = Stopwatch()..start();
  await exporter.cancel();
  await _expectCancelled('⑥ 取消後暫存檔清掉', future, m3Base, cancelName, watch);
  await _check('㉒㉓ 取消後相簿紀錄');

  // ㉑ 硬體失敗改 x264
  final fallback = await _m3Export(
    '㉑ 硬體失敗改 x264',
    short,
    'm3_${run}_fallback.mp4',
    using: BrokenHardwareRunner(runner),
  );
  if (fallback != null) {
    await _checkOutput(
      '㉑ 硬體失敗改 x264',
      wide,
      short,
      fallback,
      brokenHardware: true,
    );
    await _check('㉑ 改用 x264 後只有一筆好的紀錄');
  }

  // ㉒ 驗證失敗
  await _m3ExpectRefused(
    '㉒ 驗證失敗不留檔',
    short,
    'm3_${run}_wrong.mp4',
    using: WrongLengthRunner(runner),
  );
  await _check('㉒ 驗證失敗後相簿紀錄');

  // ⑦ 同名要拒絕、原檔內容不變
  final sameName = 'm3_${run}_same.mp4';
  final first = await _m3Export('⑦ 第 1 次', short, sameName);
  if (first != null) {
    final copy = File('$base/m3_same_copy.bin');
    File(first.outputPath).copySync(copy.path);
    await _m3ExpectRefused(
      '⑦ 同名第 2 次被拒絕',
      const Clip(file: portrait, start: 0, end: 60),
      sameName,
    );
    final ffmpeg = await runner
        .startFfmpeg(
          buildExportArguments(
            short,
            videoLength: wide.info.lengthInFrames,
            bitrate: wide.info.bitrate,
            outputPath: first.outputPath,
          ),
        )
        .result;
    final unchanged = await _sameBytes(copy.path, first.outputPath);
    if (!ffmpeg.success && unchanged) {
      pass('⑦ FFmpeg -n 也拒絕，原檔逐位元組不變');
    } else {
      fail(
        '⑦ FFmpeg -n 也拒絕，原檔逐位元組不變',
        'success=${ffmpeg.success}，不變=$unchanged\n${_tail(ffmpeg.output)}',
      );
    }

    // ⑪ 只差大小寫
    final before = _m3Files();
    String outcome;
    try {
      await Exporter(runner).export(
        const Clip(file: portrait, start: 0, end: 60),
        baseDirectory: m3Base,
        fileName: sameName.toUpperCase().replaceAll('.MP4', '.mp4'),
      );
      outcome = '匯出成功';
    } catch (e) {
      outcome = '被拒絕：$e';
    }
    final detail = '$outcome\n多了：${_addedSince(before)}';
    if (File(first.outputPath).existsSync() &&
        await _sameBytes(copy.path, first.outputPath)) {
      pass('⑪ 只差大小寫：原檔沒被蓋掉', detail);
    } else {
      fail('⑪ 只差大小寫：原檔沒被蓋掉', detail);
    }
    await _check('⑪ 只差大小寫');
    copy.deleteSync();
  }

  // ⑭～⑰ 怪檔名
  const tiny = Clip(file: landscape, start: 0, end: 60);
  final names = {
    // 83 個中文字 + .mp4 = 253 位元組；暫存檔名是 265，超過 255
    '⑭ 暫存檔名超過 255 位元組': '${'長' * 83}.mp4',
    '⑮ 特殊符號': 'm3_${run}_a:b?c*d"e.mp4',
    '⑮ 其他符號 < > |': 'm3_${run}_a<b>c|d.mp4',
    '⑮ 中文和空白': 'm3_$run 中文 檔名.mp4',
    '⑮ emoji': 'm3_${run}_🎬.mp4',
    '⑯ 點開頭': '.m3_$run.mp4',
    '⑰ 大寫副檔名': 'm3_${run}_upper.MP4',
  };
  for (final MapEntry(key: label, value: name) in names.entries) {
    await _m3TryName(label, tiny, name);
  }

  // ㉛ 同名的舊暫存檔會被清掉，能正常匯出
  final staleName = 'm3_${run}_stale.mp4';
  try {
    final stale = File(Exporter.tempPathFor('$m3Dir/$staleName'))
      ..writeAsStringSync('half');
    final result = await _m3Export('㉛ 有舊暫存檔', tiny, staleName);
    if (result != null) {
      if (stale.existsSync()) {
        fail('㉛ 有舊暫存檔', '匯出成功但舊暫存檔還在');
      } else {
        pass('㉛ 有舊暫存檔：清掉後正常匯出');
      }
    }
  } on FileSystemException catch (e) {
    fail('㉛ 有舊暫存檔', '$e');
  }

  // ㉚ 連續 10 次
  final before = _m3Files();
  final times = <int>[];
  for (var i = 1; i <= 10; i++) {
    final watch = Stopwatch()..start();
    final result = await _m3Export('㉚ 第 $i 次', tiny, 'm3_${run}_rep_$i.mp4');
    if (result == null) break;
    times.add(watch.elapsedMilliseconds);
  }
  final added = _addedSince(before);
  if (added.length == 10 && !added.any((n) => n.endsWith(tempSuffix))) {
    pass('㉚ 連續匯出 10 次', '每次 ms：$times');
  } else {
    fail('㉚ 連續匯出 10 次', '多了 $added');
  }
  await _check('㉚ 連續 10 次後相簿紀錄');

  // ㉖ 匯出中按 Home
  log('HOME_NOW（現在按 Home，約 5 秒後切回來）');
  final homeResult = await _m3Export('㉖ 匯出中切到背景', whole, 'm3_${run}_home.mp4');
  if (homeResult != null) {
    await _checkOutput(
      '㉖ 匯出中切到背景',
      long,
      whole,
      homeResult,
      brokenHardware: false,
    );
  }

  // ⑨ 速度：直接寫 Movies/ 對照「寫 app 暫存 + 複製進相簿」（方法 2）
  final writer = MediaStoreGalleryWriter();
  for (var i = 1; i <= 3; i++) {
    final direct = Stopwatch()..start();
    final a = await _m3Export('⑨ 直接寫', whole, 'm3_${run}_speed_$i.mp4');
    direct.stop();
    if (a == null) break;
    try {
      final indirect = Stopwatch()..start();
      final b = await Exporter(
        runner,
      ).export(whole, baseDirectory: base, fileName: 'm3_${run}_speed_$i.mp4');
      final exportMs = indirect.elapsedMilliseconds;
      await writer.putVideo(b.outputPath, album: 'cutlog-m3-speed');
      indirect.stop();
      note(
        '⑨ 速度第 $i 次',
        '方法 3：${direct.elapsedMilliseconds} ms\n'
            '方法 2：${indirect.elapsedMilliseconds} ms'
            '（匯出 $exportMs ms），檔案 ${File(b.outputPath).lengthSync()} 位元組',
      );
      File(b.outputPath).deleteSync();
    } catch (e) {
      fail('⑨ 方法 2 對照組第 $i 次', '$e');
      break;
    }
  }

  // ⑩ 留一個暫存檔給重裝後的階段用
  try {
    File('$m3Dir/$reinstallTmp').writeAsStringSync('half');
  } on FileSystemException catch (e) {
    fail('⑩ 準備重裝用的暫存檔', '$e');
  }
  await _check('⑳㉓ 全部跑完（可以打開相簿 app 看）');
}

// ⑤㉘ 匯出到一半被強制關掉
Future<void> _m3Kill() async {
  final tmp = File(Exporter.tempPathFor('$m3Dir/$killExportName'));
  const whole = Clip(file: longVideo, start: 0, end: 60 * 120);

  if (!tmp.existsSync()) {
    final old = File('$m3Dir/$killExportName');
    if (old.existsSync()) old.deleteSync();
    log('KILL_WINDOW_START（約 8 秒後用 adb 強制關掉 app）');
    await _m3Export(
      '⑤ 時間窗的匯出',
      whole,
      killExportName,
      using: BrokenHardwareRunner(runner),
    );
    log('INFO 沒有被關掉（⑤ 這次沒驗到）');
    return;
  }

  note('⑤ 強制關掉後留下的東西', '暫存檔大小 ${tmp.lengthSync()}\n${_m3Files()}');
  await _check('⑤ 被關掉後、清理前的相簿紀錄', seconds: 15);
  final report = await Exporter.deleteLeftoverTempFiles(Directory(m3Dir));
  final detail = '刪掉：${report.deleted}\n失敗：${report.failures}';
  if (!tmp.existsSync() && report.failures.isEmpty) {
    pass('㉘ 開 app 清殘留', detail);
  } else {
    fail('㉘ 開 app 清殘留', detail);
  }
  await _check('㉘ 清理後的相簿紀錄');
}

// ⑫⑬㉙ 別人的檔案。權限允許、不允許各跑一次；每次都要重新用 adb 放檔
Future<void> _m3Foreign(String base) async {
  final source = await _cachedSource(base);
  final clip = Clip(file: source, start: 0, end: 60);

  String describe(String name) {
    final path = '$m3Dir/$name';
    String content;
    try {
      content = File(path).readAsStringSync();
    } on FileSystemException catch (e) {
      content = '讀不到：$e';
    } on FormatException catch (e) {
      content = '不是文字（被蓋掉了？）：${e.message}';
    }
    return '$name：type=${FileSystemEntity.typeSync(path)}，內容=$content';
  }

  note(
    '⑫㉙ app 看不看得到別人的檔',
    '列表：${_m3Files()}\n${describe(foreignFinal)}\n'
        '${describe(foreignRename)}\n${describe(foreignTmp)}\n'
        '（看不到的話，先確認 adb 有放這三個檔）',
  );

  // ⑫ 匯出成同名
  try {
    await Exporter(runner)
        .export(clip, baseDirectory: m3Base, fileName: foreignFinal);
    fail('⑫ 同名是別人的檔：要被拒絕', '匯出成功了\n${describe(foreignFinal)}');
  } catch (e) {
    note('⑫ 同名是別人的檔：被拒絕', '$e\n${describe(foreignFinal)}');
  }

  // ⑫ 改名蓋到別人的檔（Exporter 最後一步的風險）
  final mine = File('$m3Dir/m3_mine_rename.mp4');
  try {
    mine.writeAsStringSync('mine');
    await mine.rename('$m3Dir/$foreignRename');
    note('⑫ 改名到別人的檔名', '改名成功（危險）\n${describe(foreignRename)}');
  } on FileSystemException catch (e) {
    note('⑫ 改名到別人的檔名', '改名失敗：$e\n${describe(foreignRename)}');
    if (mine.existsSync()) mine.deleteSync();
  }

  // ⑬ 暫存檔位置是別人的檔
  try {
    await Exporter(runner).export(
      clip,
      baseDirectory: m3Base,
      fileName: foreignTmp.replaceAll(tempSuffix, '.mp4'),
    );
    note('⑬ 暫存檔是別人的', '匯出成功了\n${describe(foreignTmp)}');
  } catch (e) {
    note('⑬ 暫存檔是別人的', '失敗：$e\n${describe(foreignTmp)}');
  }

  final report = await Exporter.deleteLeftoverTempFiles(Directory(m3Dir));
  note('⑬ 清殘留碰到別人的暫存檔', '刪掉：${report.deleted}\n失敗：${report.failures}');
  await _check('⑫⑬ 用 adb 確認三個檔的內容', seconds: 15);
}

// ⑩ 解除安裝再裝回來之後
Future<void> _m3Reinstall(String base) async {
  final files = _m3Files();
  note('⑩ 重裝後看得到的檔案', '$files');
  final video = files.keys
      .where((n) => n.startsWith('m3_') && n.endsWith('_橫拍.mp4'))
      .firstOrNull;
  if (video != null) {
    try {
      final source = await _cachedSource(base);
      await Exporter(runner).export(
        Clip(file: source, start: 0, end: 60),
        baseDirectory: m3Base,
        fileName: video,
      );
      fail('⑩ 重裝後同名要拒絕', '匯出成功了：$video');
    } catch (e) {
      note('⑩ 重裝後匯出同名', '$e');
    }
    try {
      File('$m3Dir/$video').deleteSync();
      note('⑩ 重裝後刪舊影片', '刪成功：$video');
    } on FileSystemException catch (e) {
      note('⑩ 重裝後刪舊影片', '刪失敗：$video\n$e');
    }
  } else {
    note('⑩ 重裝後找不到舊影片', '看不到任何 m3_*_橫拍.mp4（或沒先跑 main 階段）');
  }
  final report = await Exporter.deleteLeftoverTempFiles(Directory(m3Dir));
  note('⑩ 重裝後清舊暫存檔', '刪掉：${report.deleted}\n失敗：${report.failures}');
  await _check('⑩ 重裝後', seconds: 15);
}

// ㉔㉕ 要人看：相簿 app 開著那個資料夾時匯出、取消
Future<void> _m3Manual() async {
  final run = DateTime.now().millisecondsSinceEpoch;
  const whole = Clip(file: longVideo, start: 0, end: 60 * 120);
  log('GALLERY_NOW（30 秒內打開相簿 app，停在 cutlog-m3 的資料夾）');
  status.value = '30 秒內打開相簿 app，停在 cutlog 資料夾';
  await Future<void>.delayed(const Duration(seconds: 30));
  for (var i = 1; i <= 3; i++) {
    final result = await _m3Export(
      '㉔ 相簿開著時匯出第 $i 次',
      whole,
      'm3_${run}_gallery_$i.mp4',
    );
    if (result != null) pass('㉔ 相簿開著時匯出第 $i 次', result.outputPath);
  }
  final name = 'm3_${run}_gallery_cancel.mp4';
  final exporter = Exporter(BrokenHardwareRunner(runner));
  final future = exporter.export(whole, baseDirectory: m3Base, fileName: name);
  future.ignore();
  await Future<void>.delayed(const Duration(seconds: 20));
  final watch = Stopwatch()..start();
  await exporter.cancel();
  await _expectCancelled('㉔ 相簿開著時取消', future, m3Base, name, watch);
  await _check('㉓㉔㉕ 看相簿、最近刪除、雲端備份', seconds: 30);
}
