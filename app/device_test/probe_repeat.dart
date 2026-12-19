// 手機測試：同一個程序連續跑 ffprobe（2026-12-19 查「偶發失敗」）。
// 打包：flutter build apk --release --target device_test/main.dart
//   --dart-define=PROBE_REPEAT=true --dart-define=PROBE_PHASE=old（或 new）
// 兩種寫法要各在「全新的程序」裡測（測完 am force-stop 再開）：舊寫法（-o）跑過後，
// 執行緒裡留著壞掉的 -o 檔名，連沒用 -o 的 ffprobe 之後也會失敗，混在一起測不準。
//   old：連跑 [rounds] 次舊寫法（照抄舊版），看哪一次開始失敗。
//   new：連跑 [rounds] 次現在的 FfmpegKitRunner.runFfprobe（挑紀錄等級），
//        每次同時有別的 FFmpeg 工作在跑（會重設紀錄等級），結果要是合法 JSON 且次次相同。
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:app/media/ffmpeg_kit_runner.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';

Future<void> runProbeRepeat({
  required String base,
  required int rounds,
  required String phase,
  required void Function(String) log,
  required void Function(String, [String]) pass,
  required void Function(String, String) fail,
}) async {
  final runner = FfmpegKitRunner();
  final video = '$base/probe_repeat.mp4';
  if (File(video).existsSync()) File(video).deleteSync();
  // 測試片：用 FFmpeg 自己產生，不碰任何個人檔案
  final made = await runner.startFfmpeg([
    '-f', 'lavfi', '-i', 'testsrc=size=320x240:rate=30:duration=1', //
    '-pix_fmt', 'yuv420p', video,
  ]).result;
  if (!made.success) {
    fail('產生測試片', made.output);
    return;
  }
  final args = [
    '-v', 'error', '-print_format', 'json', //
    '-show_streams', '-show_format', video,
  ];

  if (phase == 'old') {
    var failures = 0;
    int? first;
    for (var i = 1; i <= rounds; i++) {
      final out = File('$base/probe_old_$i.out');
      final session = await FFprobeKit.executeWithArguments([
        '-o',
        out.path,
        ...args,
      ]);
      final code = await session.getReturnCode();
      if (code == null || !code.isValueSuccess() || !out.existsSync()) {
        failures++;
        first ??= i;
        final text = await session.getAllLogsAsString(5000) ?? '';
        log('INFO 舊寫法第 $i 次失敗：${text.split('\n').first}');
      }
      if (out.existsSync()) out.deleteSync();
    }
    log('RESULT 舊寫法（-o）$rounds 次：失敗 $failures 次，第一次失敗在第 ${first ?? '-'} 次');
    if (failures == 0) {
      pass('舊寫法 $rounds 次', '沒有失敗');
    } else {
      fail('舊寫法 $rounds 次', '失敗 $failures 次，第一次在第 $first 次');
    }
    return;
  }

  var failures = 0;
  var different = 0;
  String? first;
  for (var i = 1; i <= rounds; i++) {
    final other = '$base/probe_other.mp4';
    if (File(other).existsSync()) File(other).deleteSync();
    // 同時跑別的 FFmpeg 工作，不等它做完
    runner.startFfmpeg(['-i', video, '-pix_fmt', 'yuv420p', other]);
    final result = await runner.runFfprobe(args);
    var ok = result.success;
    if (ok) {
      try {
        final json = jsonDecode(result.output) as Map<String, dynamic>;
        ok = (json['streams'] as List).isNotEmpty && json['format'] != null;
      } on FormatException {
        ok = false;
      }
    }
    if (!ok) {
      failures++;
      log('INFO 新寫法第 $i 次失敗：${result.output.split('\n').take(3).join(' | ')}');
    } else {
      first ??= result.output;
      if (result.output != first) different++;
    }
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
  log('RESULT 新寫法 $rounds 次：失敗 $failures 次，跟第一次結果不同 $different 次');
  if (failures == 0 && different == 0) {
    pass('新寫法 $rounds 次', '0 次失敗、結果逐字相同（${first?.length} 字元）');
  } else {
    fail('新寫法 $rounds 次', '失敗 $failures、不同 $different');
  }
}
