// 手機上的整合測試入口（不進正式 app）。
// 打包：flutter build apk --release --target device_test/main.dart
// 只測存相簿：再加 --dart-define=GALLERY_ONLY=true
// 只測 P6（存到一半被關掉）：再加 --dart-define=P6_ONLY=true
// 開正式 app 畫面、但匯出時硬體編碼一定失敗（看改用 x264 的畫面）：
// --dart-define=FORCE_X264=true（不跑自動測試，上面幾個開關無效）
// 存相簿一律用原生 MediaStore（存到 Movies/cutlog）。
// 結果印在 logcat，每行開頭是 CUTLOG_TEST。
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;

import 'package:app/data/app_database.dart';
import 'package:app/data/timeline_store.dart';
import 'package:app/logic/clip.dart';
import 'package:app/logic/export_command.dart';
import 'package:app/logic/export_text.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/text_json.dart' show validateTexts;
import 'package:app/logic/timeline_data.dart';
import 'package:app/logic/frame_time.dart';
import 'package:app/main.dart' show MainApp;

import 'preview_compare.dart';
import 'probe_repeat.dart';

import 'package:app/media/exporter.dart';
import 'package:app/media/content_uri_runner.dart';
import 'package:app/media/ffmpeg_kit_runner.dart';
import 'package:app/media/gallery_saver.dart';
import 'package:app/media/media_runner.dart';
import 'package:app/media/text_render.dart';
import 'package:app/media/video_info.dart';
import 'package:app/ui/export_controller.dart';
import 'package:app/ui/import_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _root = '/storage/emulated/0';
const landscape = '$_root/DCIM/Camera/VID_20261124_111521.mp4';
const portrait = '$_root/DCIM/Camera/VID_20261126_064721.mp4';
const longVideo = '$_root/DCIM/Camera/lv_0_20261108163133.mp4';
const chinesePath = '$_root/Pictures/Gallery/owner/我/VID_20240304_154405.mp4';

const galleryOnly = bool.fromEnvironment('GALLERY_ONLY');
const p6Only = bool.fromEnvironment('P6_ONLY');
const forceX264 = bool.fromEnvironment('FORCE_X264');

/// 測試資料夾裡 4 支影片的 MediaStore 編號（逗號分隔，照 a,b,c,d）。
/// 有給就只跑「相簿位置多段匯出」。素材規格見 [_safTimeline]。
const safIds = String.fromEnvironment('SAF_IDS');

/// `=true` 就只跑「速度與音量匯出」（見 [_speedTimeline]）。
const speedOnly = bool.fromEnvironment('SPEED_ONLY');

/// `=true` 就只跑「文字匯出」（見 [_textTimeline]）。
const textOnly = bool.fromEnvironment('TEXT_ONLY');

/// 壓力測試：讀使用者現有的時間軸（只讀），在記憶體裡亂加文字匯出，再測取消、失敗。
const stressUser = bool.fromEnvironment('STRESS_USER');

/// 預覽畫面 vs 匯出同一格的文字外框比對（第 4 步小項 8），見 preview_compare.dart。
const previewCompare = bool.fromEnvironment('PREVIEW_COMPARE');

/// 同一份比對程式裡的畫質（PSNR）測試：PSNR_ENCODER=hardware 或 x264。
const psnrEncoder = String.fromEnvironment('PSNR_ENCODER');

/// 連續跑 ffprobe 看會不會失敗（2026-12-19），見 probe_repeat.dart。
const probeRepeat = bool.fromEnvironment('PROBE_REPEAT');
const stressRamp = bool.fromEnvironment('STRESS_RAMP');
const stressCount = int.fromEnvironment('STRESS_COUNT', defaultValue: 1000);

/// P6 假檔案大小（MB）：要大到寫入要好幾秒，adb 才來得及關掉。
const killFileMegabytes = 4096;

final runner = FfmpegKitRunner();
final status = ValueNotifier<String>('測試中…');
final shots = ValueNotifier<List<String>>(const []);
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
  if (forceX264) {
    runApp(
      ProviderScope(
        overrides: [
          exporterProvider.overrideWith(
            (ref) =>
                Exporter(BrokenHardwareRunner(ref.watch(mediaRunnerProvider))),
          ),
        ],
        child: const MainApp(),
      ),
    );
    return;
  }
  if (probeRepeat) {
    runApp(
      const MaterialApp(
        home: Scaffold(body: Center(child: Text('probe repeat'))),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      log('START probe-repeat');
      try {
        final base = await _environment();
        if (base == null) return;
        await runProbeRepeat(
          base: base,
          rounds: 30,
          phase: const String.fromEnvironment('PROBE_PHASE'),
          log: log,
          pass: pass,
          fail: fail,
        );
      } catch (e, stack) {
        fail('測試程式本身出錯', '$e\n$stack');
      } finally {
        log('SUMMARY pass=$passed fail=$failed');
        log('DONE');
      }
    });
    return;
  }
  if (previewCompare || psnrEncoder.isNotEmpty) {
    runApp(_PreviewCompareHost());
    WidgetsBinding.instance.addPostFrameCallback((_) => _runPreviewCompare());
    return;
  }
  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: ValueListenableBuilder<String>(
            valueListenable: status,
            builder: (context, value, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(value),
                // 文字匯出測試：把匯出影片的幾格畫面顯示出來，用 adb 截圖看
                ValueListenableBuilder<List<String>>(
                  valueListenable: shots,
                  builder: (context, files, _) => Column(
                    children: [
                      for (final f in files)
                        SizedBox(width: 360, child: Image.file(File(f))),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) => _runAll());
}

final _compareHost = ValueNotifier<Widget?>(null);

class _PreviewCompareHost extends StatelessWidget {
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Widget?>(
    valueListenable: _compareHost,
    builder: (context, editor, _) => editor ?? _ShotsView(),
  );
}

class _ShotsView extends StatelessWidget {
  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: SafeArea(
        child: ValueListenableBuilder<List<String>>(
          valueListenable: shots,
          builder: (context, files, _) => ListView(
            children: [
              Text(status.value),
              for (var i = 0; i + 1 < files.length; i += 2)
                Row(
                  children: [
                    Expanded(child: Image.file(File(files[i]))),
                    Expanded(child: Image.file(File(files[i + 1]))),
                  ],
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<void> _runPreviewCompare() async {
  log('START preview-compare');
  try {
    final base = await _environment();
    if (base == null) return;
    if (psnrEncoder.isNotEmpty) {
      await runPsnr(
        base: base,
        encoderName: psnrEncoder,
        wrap: (r) => psnrEncoder == 'x264' ? BrokenHardwareRunner(r) : r,
        log: log,
        pass: pass,
        fail: fail,
      );
      return;
    }
    final files = await runPreviewCompare(
      base: base,
      log: log,
      pass: pass,
      fail: fail,
      host: _compareHost,
      settle: (d) => Future<void>.delayed(d),
      unusedRunner: runner,
    );
    shots.value = files;
  } catch (e, stack) {
    fail('測試程式本身出錯', '$e\n$stack');
  } finally {
    log('SUMMARY pass=$passed fail=$failed');
    log('DONE');
    status.value = '完成：通過 $passed，失敗 $failed';
  }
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
    if (safIds.isNotEmpty) {
      await _safTimeline(base);
      return;
    }
    if (speedOnly) {
      await _speedTimeline(base);
      return;
    }
    if (stressUser) {
      await _stressUser(base);
      return;
    }
    if (textOnly) {
      await _textTimeline(base);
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
    const [
      ExportSource(
        clip: Clip(file: landscape, start: 0, end: 60),
        videoLength: 864,
        hasAudio: true,
      ),
    ],
    canvas: const ExportCanvas(1920, 1080),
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
      const [
        ExportSource(
          clip: Clip(file: longVideo, start: 0, end: 60 * 120),
          videoLength: 60 * 140,
          hasAudio: true,
        ),
      ],
      canvas: const ExportCanvas(1920, 1080),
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

/// 多段接起來：橫拍 60fps → 直拍 30fps → 長片中段 → 同一支橫拍再一次。
Future<void> _timeline(String base) async {
  const clips = [
    Clip(file: portrait, start: 60, end: 241), // 直的放第一段：整支是直的
    Clip(file: landscape, start: 120, end: 301),
    Clip(file: longVideo, start: 4230, end: 4411),
    Clip(file: landscape, start: 0, end: 61),
  ];
  const label = '多段接起來';
  final watch = Stopwatch()..start();
  try {
    final result = await Exporter(runner)
        .export(clips, baseDirectory: base, fileName: 'timeline.mp4');
    watch.stop();
    final info = await readVideoInfo(runner, result.outputPath);
    final expected = frameToSeconds(
      clips.fold(0, (sum, c) => sum + c.end - c.start),
    );
    final raw = (await runner.runFfprobe(_probeArgs(result.outputPath))).output;
    final detail =
        '耗時 ${watch.elapsedMilliseconds} ms，編碼器 ${result.encoderUsed}\n'
        '應該 $expected 秒、1080×1920、30fps\n'
        '輸出：${_describeInfo(info)}\n'
        'ffprobe：\n$raw';
    final ok =
        result.encoderUsed == Encoder.hardware &&
        (info.videoSeconds - expected).abs() <= 1 / exportFps + 0.00001 &&
        info.displayWidth == 1080 &&
        info.displayHeight == 1920 &&
        info.rotation == 0 &&
        (info.fps - exportFps).abs() <= 0.5 &&
        info.hasAudio;
    ok
        ? pass(label, detail)
        : fail(label, '$detail\n硬體失敗原因：${result.hardwareFailure}');
  } catch (e, stack) {
    fail(label, '$e\n$stack');
  }
}

/// 跟匯入的片段一樣用 content 位置匯出，成品存進相簿給電腦抓下來看。
/// a：720×1280 30fps 紅；b：1280×720 60fps 綠；c：640×480 24fps 藍、沒聲音；
/// d：1920×1080 轉 90 度 30fps 黃。
Future<void> _safTimeline(String base) async {
  final uris = [
    for (final id in safIds.split(','))
      'content://media/external/video/media/$id',
  ];
  final clips = [
    Clip(file: uris[0], start: 60, end: 180),
    Clip(file: uris[1], start: 30, end: 120),
    Clip(file: uris[2], start: 0, end: 90),
    Clip(file: uris[3], start: 60, end: 150),
  ];
  const label = '相簿位置多段匯出';
  final container = ProviderContainer();
  try {
    final media = container.read(mediaRunnerProvider);
    final result = await Exporter(media)
        .export(clips, baseDirectory: base, fileName: 'saf_timeline.mp4');
    final info = await readVideoInfo(runner, result.outputPath);
    final saved = await GallerySaver(
      MediaStoreGalleryWriter(),
      exportDirectory: File(result.outputPath).parent.path,
    ).save(result.outputPath);
    pass(
      label,
      '編碼器 ${result.encoderUsed}\n${_describeInfo(info)}\n'
      'SAVED ${saved.location}',
    );
  } catch (e, stack) {
    fail(label, '$e\n$stack');
  } finally {
    container.dispose();
  }
}

/// 同一段橫拍（原片 0～3 秒）接 6 次，只差速度和音量，成品存進相簿讓電腦抓下來量。
/// 時間軸上依序：1.0x/100%、1.0x/50%、1.0x/200%、1.0x/0%、2.0x/100%、0.5x/100%
/// → 預期長度 3+3+3+3+1.5+6 = 19.5 秒。
Future<void> _speedTimeline(String base) async {
  const clips = [
    Clip(file: landscape, start: 0, end: 180),
    Clip(file: landscape, start: 0, end: 180, volume: 50),
    Clip(file: landscape, start: 0, end: 180, volume: 200),
    Clip(file: landscape, start: 0, end: 180, volume: 0),
    Clip(file: landscape, start: 0, end: 180, speed: 200),
    Clip(file: landscape, start: 0, end: 180, speed: 50),
  ];
  const label = '速度與音量匯出';
  try {
    final result = await Exporter(runner)
        .export(clips, baseDirectory: base, fileName: 'speed_timeline.mp4');
    final info = await readVideoInfo(runner, result.outputPath);
    final saved = await GallerySaver(
      MediaStoreGalleryWriter(),
      exportDirectory: File(result.outputPath).parent.path,
    ).save(result.outputPath);
    pass(
      label,
      '編碼器 ${result.encoderUsed}\n${_describeInfo(info)}\n'
      'SAVED ${saved.location}',
    );
  } catch (e, stack) {
    fail(label, '$e\n$stack');
  }
}

/// 文字匯出（第 4 步小項 3）：黑底片段上疊白字，取像素確認每句剛好在預期那格
/// 出現、預期那格消失；再驗 ffprobe 的格式和一個 100 句＋變速的時間軸。
Future<void> _textTimeline(String base) async {
  TextItem item(
    List<Clip> clips,
    String text,
    int clip,
    int offset,
    int length, {
    TextLook look = const TextLook(),
    int track = 0,
  }) {
    final c = clips[clip];
    final from = c.start * 100 + offset * c.speed;
    return TextItem(
      text: text,
      clip: clip,
      from: from,
      to: from + length * c.speed,
      track: track,
      look: look,
    );
  }

  final clips = [
    Clip.black(frames: 600),
    Clip.black(frames: 301),
    const Clip(file: landscape, start: 0, end: 180),
  ];
  final texts = [
    item(clips, '開始 odd', 0, 61, 180),
    item(
      clips,
      '跨過接縫 Seam',
      0,
      570,
      180,
      look: const TextLook(y: 0.22, size: 40),
    ),
    item(
      clips,
      '接縫對齊 emoji 😀',
      1,
      0,
      150,
      track: 1,
      look: const TextLook(y: 0.7, size: 40),
    ),
    item(clips, '半在畫面外', 0, 300, 60, look: const TextLook(x: 1.0)),
    item(
      clips,
      '這是一句很長很長的中文句子，用來確認匯出後換行跟預覽一樣，不會變成一行',
      1,
      200,
      60,
      look: const TextLook(y: 0.85, size: 40),
    ),
  ];
  const label = '文字匯出';
  const frame = Size(1920, 1080);
  final watch = Stopwatch()..start();
  try {
    final result = await Exporter(runner).export(
      clips,
      texts: texts,
      baseDirectory: base,
      fileName: 'text_timeline.mp4',
    );
    final seconds = watch.elapsedMilliseconds / 1000;
    final out = result.outputPath;
    final info = await readVideoInfo(runner, out);
    final raw = jsonDecode(
      (await runner.runFfprobe(_probeArgs(out))).output,
    ) as Map<String, Object?>;
    final video = (raw['streams'] as List)
        .cast<Map<String, Object?>>()
        .firstWhere((s) => s['codec_type'] == 'video');
    final problems = <String>[];
    final lines = <String>[
      '編碼器 ${result.encoderUsed}，匯出 $seconds 秒',
      _describeInfo(info),
      'pix_fmt ${video['pix_fmt']}，color_range ${video['color_range']}，'
          'nb_frames ${video['nb_frames']}',
    ];
    final counts = exportFrameCounts(clips);
    final expectedFrames = counts.fold(0, (a, b) => a + b);
    if ('${video['nb_frames']}' != '$expectedFrames') {
      problems.add('格數不是 $expectedFrames');
    }
    if (video['pix_fmt'] != 'yuv420p') problems.add('pix_fmt 不是 yuv420p');
    if (video['color_range'] != 'tv') problems.add('color_range 不是 tv');
    if (info.displayWidth != 1920 || info.displayHeight != 1080) {
      problems.add('解析度不是 1920×1080');
    }
    if (Directory('$base/text-tmp').existsSync()) {
      problems.add('文字暫存資料夾沒刪');
    }

    final cues = exportTextCues(clips, texts);
    for (final cue in cues) {
      final t = texts[cue.index];
      final rect = textImageRect(layoutText(t.text, t.look), t.look, frame);
      // 圖片外框裁到畫面內，偶數座標（extractplanes 後 crop 不受色度限制，但保險）
      final x = rect.x < 0 ? 0 : rect.x;
      final y = rect.y < 0 ? 0 : rect.y;
      final right = (rect.x + rect.width).clamp(0, 1920);
      final bottom = (rect.y + rect.height).clamp(0, 1080);
      final w = right - x;
      final h = bottom - y;
      Future<int> maxLuma(int n) async {
        final file = '$base/luma.raw';
        if (File(file).existsSync()) File(file).deleteSync();
        final r = await runner.startFfmpeg([
          '-v',
          'error',
          '-i',
          out,
          '-vf',
          "select='eq(n,$n)',extractplanes=y,crop=$w:$h:$x:$y",
          '-frames:v',
          '1',
          '-f',
          'rawvideo',
          file,
        ]).result;
        if (!r.success) throw StateError('取像素失敗：${r.output}');
        final bytes = File(file).readAsBytesSync();
        if (bytes.length != w * h) {
          throw StateError('取到 ${bytes.length} 位元組，預期 ${w * h}');
        }
        var max = 0;
        for (final b in bytes) {
          if (b > max) max = b;
        }
        return max;
      }

      final before = await maxLuma(cue.start - 1);
      final first = await maxLuma(cue.start);
      final last = await maxLuma(cue.end - 1);
      final after = await maxLuma(cue.end);
      lines.add(
        '「${t.text}」輸出格 ${cue.start}～${cue.end}：前一格 $before、'
        '第一格 $first、最後一格 $last、結束那格 $after '
        '（框 $x,$y ${w}x$h）',
      );
      // 其他句可能剛好疊在同一個位置，只有沒被別句蓋到時才算數
      final overlaps = cues.any((o) {
        if (o.index == cue.index) return false;
        final ot = texts[o.index];
        final or = textImageRect(layoutText(ot.text, ot.look), ot.look, frame);
        final shares =
            or.x < rect.x + rect.width &&
            rect.x < or.x + or.width &&
            or.y < rect.y + rect.height &&
            rect.y < or.y + or.height;
        return shares && (o.start - 1 <= cue.end && cue.start - 1 <= o.end);
      });
      if (overlaps) {
        lines.add('  （跟別句位置、時間有重疊，這句不判斷）');
        continue;
      }
      if (before > 60) problems.add('「${t.text}」開始前一格就有字');
      if (first < 200) problems.add('「${t.text}」開始那格沒有字');
      if (last < 200) problems.add('「${t.text}」最後一格沒有字');
      if (after > 60) problems.add('「${t.text}」結束那格還有字');
    }
    File('$base/luma.raw').deleteSync();
    // 長中文句（輸出格 415）和 emoji 句（輸出格 330）各存一張，顯示在螢幕上
    final pngs = <String>[];
    for (final n in [415, 330]) {
      final png = '$base/shot_$n.png';
      final r = await runner.startFfmpeg([
        '-v',
        'error',
        '-y',
        '-i',
        out,
        '-vf',
        "select='eq(n,$n)'",
        '-frames:v',
        '1',
        png,
      ]).result;
      if (!r.success) {
        problems.add('存第 $n 格畫面失敗：${r.output}');
      } else {
        pngs.add(png);
      }
    }
    shots.value = pngs;
    if (problems.isEmpty) {
      pass(label, lines.join('\n'));
    } else {
      fail(label, '$problems\n${lines.join('\n')}');
    }
  } catch (e, stack) {
    fail(label, '$e\n$stack');
  }

  // 100 句＋變速＋影片段（記錄時間，驗格式）
  const many = '100 句文字＋變速';
  try {
    final manyClips = [
      Clip.black(frames: 600),
      const Clip(file: landscape, start: 0, end: 600, speed: 200),
    ];
    final manyTexts = [
      for (var i = 0; i < 100; i++)
        item(
          manyClips,
          '第 $i 句',
          0,
          i * 5,
          30,
          track: i % 10,
          look: TextLook(x: 0.1 + (i % 9) * 0.1, y: 0.1 + (i % 8) * 0.1),
        ),
    ];
    final watch2 = Stopwatch()..start();
    final result = await Exporter(runner).export(
      manyClips,
      texts: manyTexts,
      baseDirectory: base,
      fileName: 'text_many.mp4',
    );
    final seconds = watch2.elapsedMilliseconds / 1000;
    final info = await readVideoInfo(runner, result.outputPath);
    final expected = exportFrameCounts(manyClips).fold(0, (a, b) => a + b) / 30;
    final problems = <String>[];
    if ((info.videoSeconds - expected).abs() > 1 / 30 + 0.001) {
      problems.add('長度 ${info.videoSeconds} 不是 $expected');
    }
    if (Directory('$base/text-tmp').existsSync()) {
      problems.add('文字暫存資料夾沒刪');
    }
    final detail =
        '編碼器 ${result.encoderUsed}，匯出 $seconds 秒，${_describeInfo(info)}';
    if (problems.isEmpty) {
      pass(many, detail);
    } else {
      fail(many, '$problems\n$detail');
    }
  } catch (e, stack) {
    fail(many, '$e\n$stack');
  }
  for (final name in ['text_timeline.mp4', 'text_many.mp4']) {
    final f = File('$base/cutlog/$name');
    if (f.existsSync()) f.deleteSync();
  }
}

Future<void> _exports(String base, Map<String, Source> sources) async {
  await _timeline(base);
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
      [clip],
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
  final diffFrames = (info.videoSeconds - expected) * exportFps;
  lines.add(
    '長度：預期 $expected 秒，實際 ${info.videoSeconds} 秒，'
    '差 ${diffFrames.toStringAsFixed(2)} 格（30fps 格）',
  );
  // 允許差 1 格；0.001 格是給 ffprobe 只印到小數點後 6 位的誤差
  if (diffFrames.abs() > 1.001) problems.add('長度差超過 1 格');

  // 15/16. 解析度、方向
  if (info.displayWidth != source.info.displayWidth ||
      info.displayHeight != source.info.displayHeight) {
    problems.add('顯示寬高跟原片不同');
  }

  // 3. 幀率
  lines.add('幀率：原片 ${source.info.fps}，輸出 ${info.fps}');
  if ((info.fps - exportFps).abs() > 0.5) problems.add('幀率不是 30');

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
    final ratio = info.bitrate! / source.info.bitrate!; // 測試用的都是 mp4，有位元率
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
    [clip],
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
    [clip],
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
    [short],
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
        const [Clip(file: landscape, start: 0, end: 60)],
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
      [
        Clip(
          file: longVideo,
          start: 0,
          end: sources[longVideo]!.info.lengthInFrames,
        ),
      ],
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

const galleryDir = '$_root/Movies/cutlog';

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
  log('INFO 相簿資料夾 $galleryDir');
  log('INFO 開始前資料夾存在=${Directory(galleryDir).existsSync()}（P12）');
  final exportDir = '$base/cutlog';
  final writer = MediaStoreGalleryWriter();
  final saver = GallerySaver(writer, exportDirectory: exportDir);

  // 上次在 P6 被強制關掉：這次啟動只回報和清理
  final killed = File('$exportDir/$killName');
  if (killed.existsSync()) {
    await _afterKill(saver, killed);
    return;
  }

  // 模擬正式 app 的啟動清理
  final before = _galleryFiles();
  final removed = await writer.removeLeftovers();
  final after = _galleryFiles();
  note(
    '啟動清理',
    '清掉 $removed 個\n清理前少掉的檔案：'
        '${before.keys.where((k) => !after.containsKey(k)).toList()}',
  );

  if (Directory(exportDir).existsSync()) {
    Directory(exportDir).deleteSync(recursive: true);
  }
  Directory(exportDir).createSync(recursive: true);

  if (!p6Only) {
    await _galleryBasics(base, saver);
    await _sameNameMany(saver);
    await _oddNames(saver);
    await _nativeCases(base, writer);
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
        [Clip(file: source, start: 60, end: 300)],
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
      const [Clip(file: landscape, start: 0, end: 60)],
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
    if ('$_root/${result.location}' != added.single) {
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
// 壓力測試：使用者的時間軸 + 亂加的大量文字

Future<void> _stressUser(String base) async {
  // 使用者的片段是相簿位置，要像正式 app 一樣先換成 FFmpeg 看得懂的代號
  final runner = ContentUriMediaRunner(
    FfmpegKitRunner(),
    resolve: safParameterForRead,
  );
  final database = AppDatabase();
  final TimelineData data;
  try {
    data = await TimelineStore(database).loadData() ?? const TimelineData();
  } finally {
    await database.close();
  }
  final clips = data.clips;
  if (clips.isEmpty) {
    fail('壓力測試', '時間軸是空的');
    return;
  }
  final total = clips.fold(0, (a, c) => a + clipFrames(c));
  log(
    'INFO 時間軸 ${clips.length} 段，$total 格，'
    '類型 ${clips.map((c) => c.type.name).toList()}，原有文字 ${data.texts.length} 句',
  );

  // 產生文字：同一條軌不重疊，其餘亂數（位置、大小、顏色、長短、內容）
  final rnd = Random(20261218);
  const pool = [
    '壓力測試',
    'Hello World',
    '這是一句很長很長的中文句子，用來確認換行不會壞掉，而且要一直換行下去',
    '😀🎉🔥 emoji',
    '1234567890',
    '左',
    '右下角的字',
  ];
  const trackCount = 12;
  final spansByTrack = List.generate(trackCount, (_) => <FrameSpan>[]);
  final starts = <int>[];
  var acc = 0;
  for (final c in clips) {
    starts.add(acc);
    acc += clipFrames(c);
  }
  final texts = <TextItem>[...data.texts];
  for (final t in data.texts) {
    if (t.track < trackCount) spansByTrack[t.track].add(data.spanOf(t));
  }
  var attempts = 0;
  while (texts.length < data.texts.length + stressCount &&
      attempts < stressCount * 30) {
    attempts++;
    final ci = rnd.nextInt(clips.length);
    final c = clips[ci];
    final len = clipFrames(c);
    if (len < minTextFrames) continue;
    final offset = rnd.nextInt(len - minTextFrames + 1);
    final length =
        minTextFrames +
        rnd.nextInt((len - offset - minTextFrames).clamp(0, 300) + 1);
    final from = c.start * 100 + offset * c.speed;
    final cand = TextItem(
      text: '${pool[rnd.nextInt(pool.length)]} #${texts.length}',
      clip: ci,
      from: from,
      to: from + length * c.speed,
      track: rnd.nextInt(trackCount),
      look: TextLook(
        x: rnd.nextDouble() * 1.2 - 0.1,
        y: rnd.nextDouble() * 1.2 - 0.1,
        size: 20 + rnd.nextInt(80),
        color: rnd.nextInt(0x1000000),
        shadow: rnd.nextBool(),
        align: TextAlignment.values[rnd.nextInt(3)],
      ),
    );
    final span = TimelineData(clips: clips).spanOf(cand);
    if (span.end - span.start < minTextFrames || span.end > total) continue;
    final spans = spansByTrack[cand.track];
    if (spans.any((o) => span.start < o.end && o.start < span.end)) continue;
    spans.add(span);
    texts.add(cand);
  }
  try {
    validateTexts(clips, texts);
  } catch (e) {
    fail('壓力測試：產生的文字自己合不合法', '$e');
    return;
  }
  var peak = 0;
  var peakAt = 0;
  final all = [for (final t in texts) data.spanOf(t)];
  for (var f = 0; f < total; f += 30) {
    final n = all.where((s) => s.start <= f && f < s.end).length;
    if (n > peak) {
      peak = n;
      peakAt = f;
    }
  }
  log(
    'INFO 產生 ${texts.length} 句文字（要求 $stressCount），'
    '同時最多約 $peak 句（時間軸第 $peakAt 格）',
  );

  // 找臨界點：句數由少到多各匯出一次；app 閃退時，最後一行「試 N 句」就是壞掉的句數
  if (stressRamp) {
    for (final n in const [340, 400, 500, 700, 1003]) {
      final w = Stopwatch()..start();
      log('INFO 試 $n 句');
      final used = texts.take(n).toList();
      try {
        final r = await Exporter(
          runner,
        ).export(clips, texts: used, baseDirectory: base, fileName: 'ramp.mp4');
        pass('壓力：$n 句', '匯出 ${w.elapsedMilliseconds / 1000} 秒');
        File(r.outputPath).deleteSync();
      } catch (e) {
        fail('壓力：$n 句', '$e');
      }
    }
    return;
  }

  // 1. 全部匯出
  final expectedFrames = exportFrameCounts(clips).fold(0, (a, b) => a + b);
  const label = '壓力：全部文字匯出';
  final watch = Stopwatch()..start();
  // 每 15 秒記一次：畫好幾張文字圖片、輸出暫存檔多大，才知道時間花在哪
  final ticker = Timer.periodic(const Duration(seconds: 15), (_) {
    final dir = Directory('$base/text-tmp');
    final pngs = dir.existsSync() ? dir.listSync().length : 0;
    final tmp = File(Exporter.tempPathFor('$base/cutlog/stress.mp4'));
    final size = tmp.existsSync() ? tmp.lengthSync() : 0;
    log(
      'INFO ${watch.elapsedMilliseconds ~/ 1000} 秒：文字圖片 $pngs 張，輸出暫存 $size 位元組',
    );
  });
  try {
    final result = await Exporter(runner)
        .export(
          clips,
          texts: texts,
          baseDirectory: base,
          fileName: 'stress.mp4',
        )
        .whenComplete(ticker.cancel);
    final seconds = watch.elapsedMilliseconds / 1000;
    final out = result.outputPath;
    final raw = jsonDecode(
      (await runner.runFfprobe(_probeArgs(out))).output,
    ) as Map<String, Object?>;
    final video = (raw['streams'] as List)
        .cast<Map<String, Object?>>()
        .firstWhere((s) => s['codec_type'] == 'video');
    final problems = <String>[];
    if ('${video['nb_frames']}' != '$expectedFrames') {
      problems.add('格數 ${video['nb_frames']}，預期 $expectedFrames');
    }
    if (video['pix_fmt'] != 'yuv420p') problems.add('pix_fmt 不是 yuv420p');
    if (Directory('$base/text-tmp').existsSync()) {
      problems.add('文字暫存資料夾沒刪');
    }
    if (result.textCleanupFailure != null) {
      problems.add('清暫存失敗：${result.textCleanupFailure}');
    }
    // 存 3 格畫面（最多文字那格、前後各 1/4 處）給人看
    final outFps = 30;
    final picks = {
      peakAt ~/ 2,
      (total ~/ 4) ~/ 2,
      (total * 3 ~/ 4) ~/ 2,
    }.toList();
    final pngs = <String>[];
    for (final n in picks) {
      final png = '$base/stress_$n.png';
      final r = await runner.startFfmpeg([
        '-v',
        'error',
        '-y',
        '-i',
        out,
        '-vf',
        "select='eq(n,$n)'",
        '-frames:v',
        '1',
        png,
      ]).result;
      if (r.success) pngs.add(png);
    }
    shots.value = pngs.take(2).toList();
    final detail =
        '編碼器 ${result.encoderUsed}，匯出 $seconds 秒，'
        '${texts.length} 句，輸出 ${video['nb_frames']} 格（預期 $expectedFrames，'
        '$outFps fps），畫面 ${picks.join('、')} 格已存成圖';
    if (problems.isEmpty) {
      pass(label, detail);
    } else {
      fail(label, '$problems\n$detail');
    }
    final f = File(out);
    if (f.existsSync()) f.deleteSync();
  } catch (e, stack) {
    fail(label, '${watch.elapsedMilliseconds / 1000} 秒後出錯：$e\n$stack');
  }

  // 2. 取消：畫文字圖片中、編碼中；3. 失敗：壞字型、輸出到不存在的資料夾
  Future<void> cancelAfter(String name, Duration wait) async {
    final exporter = Exporter(runner);
    final future = exporter.export(
      clips,
      texts: texts,
      baseDirectory: base,
      fileName: 'stress_cancel.mp4',
    );
    await Future<void>.delayed(wait);
    final w = Stopwatch()..start();
    await exporter.cancel();
    try {
      await future;
      fail(name, '沒有被取消，匯出完成了（等太久？）');
    } on ExportCancelledException {
      final dir = Directory('$base/text-tmp');
      final tmp = File(Exporter.tempPathFor('$base/cutlog/stress_cancel.mp4'));
      final problems = <String>[
        if (dir.existsSync()) '文字暫存資料夾還在（${dir.listSync().length} 個檔）',
        if (tmp.existsSync()) '影片暫存檔還在',
      ];
      if (problems.isEmpty) {
        pass(name, '取消到結束 ${w.elapsedMilliseconds} ms，文字圖片和暫存檔都已刪');
      } else {
        fail(name, problems.join('、'));
      }
    } catch (e) {
      fail(name, '丟的不是取消：$e');
    }
  }

  await cancelAfter('壓力：畫圖片途中取消', const Duration(milliseconds: 400));
  await cancelAfter('壓力：編碼途中取消', const Duration(seconds: 12));

  Future<void> failCase(
    String name,
    List<TextItem> failTexts,
    String fileName,
  ) async {
    try {
      await Exporter(runner).export(
        clips,
        texts: failTexts,
        baseDirectory: base,
        fileName: fileName,
      );
      fail(name, '應該失敗卻成功了');
    } on ExportCancelledException {
      fail(name, '丟成取消了');
    } catch (e) {
      final dir = Directory('$base/text-tmp');
      if (dir.existsSync()) {
        fail(name, '失敗了但文字暫存資料夾還在：$e');
      } else {
        pass(name, '失敗後文字暫存資料夾已刪。錯誤訊息：$e');
      }
    }
  }

  final badFont = [
    ...texts.take(200),
    TextItem(
      text: '壞字型',
      clip: texts.first.clip,
      from: texts.first.from,
      to: texts.first.to,
      track: 99,
      look: const TextLook(font: 'noSuchFont'),
    ),
  ];
  await failCase('壓力：畫到一半遇到壞字型，失敗後清暫存', badFont, 'stress_bad.mp4');
  await failCase(
    '壓力：圖片都畫好、FFmpeg 寫不出輸出檔，失敗後清暫存',
    texts.take(50).toList(),
    '${'x' * 300}.mp4', // 檔名超過 255 字，FFmpeg 開不了輸出檔
  );
}
