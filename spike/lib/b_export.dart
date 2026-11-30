// 實驗 B：FFmpeg 匯出（spike，可丟掉，不搬進正式程式）
// 把每支測試影片的第 2～5 秒剪成新影片，用 specs/00-spike.md 方法清單的 6 種方法。
// 每個輸出都量：耗時、大小、ffprobe（長度、解析度、旋轉、pix_fmt）、和原片同一段比 SSIM／PSNR。
//
// 自動測試：`am start ... --es route /bauto`，結果印到 logcat，每行開頭是 B。
// 輸出放在手機 /sdcard/Movies/cutlog_b/，之後用 adb 拉回電腦再用 ffprobe 複驗。
import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/material.dart';

/// 測試影片（和實驗 A2 共用，由 adb 放到手機 Movies 資料夾）。
const Map<String, String> kBClips = {
  '橫拍': '/storage/emulated/0/Movies/a2_a.mp4',
  '直拍': '/storage/emulated/0/Movies/a2_b_portrait.mp4',
  '11/8長片': '/storage/emulated/0/Movies/a2_b.mp4',
};

const String kBOutDir = '/storage/emulated/0/Movies/cutlog_b';

/// 剪的範圍（秒）。
const double kCutStart = 2;
const double kCutLen = 3;

/// 跑 FFmpeg；失敗丟出含完整輸出的錯誤；成功回傳完整輸出（量 SSIM 要用）。
Future<String> _ffmpeg(List<String> args) async {
  final session = await FFmpegKit.executeWithArguments(['-y', ...args]);
  final code = await session.getReturnCode();
  final logs = await session.getAllLogsAsString() ?? '';
  if (!ReturnCode.isSuccess(code)) {
    throw StateError(
      'FFmpeg 回傳碼：$code\n指令：${args.join(' ')}\n--- 完整輸出 ---\n$logs',
    );
  }
  return logs;
}

/// 跑 ffprobe，回傳輸出文字。
Future<String> _ffprobe(List<String> args) async {
  final session = await FFprobeKit.executeWithArguments(args);
  final code = await session.getReturnCode();
  final out = await session.getOutput() ?? '';
  if (!ReturnCode.isSuccess(code)) {
    throw StateError('ffprobe 回傳碼：$code\n指令：${args.join(' ')}\n$out');
  }
  return out.trim();
}

/// x264 的共用編碼參數（畫質底線：-pix_fmt yuv420p）。
List<String> _x264(String preset, int crf) => [
  '-c:v',
  'libx264',
  '-preset',
  preset,
  '-crf',
  '$crf',
  '-pix_fmt',
  'yuv420p',
];

const List<String> _aac = ['-c:a', 'aac', '-b:a', '192k'];

class BExportPage extends StatefulWidget {
  const BExportPage({super.key, this.autoRun = false});

  final bool autoRun;

  @override
  State<BExportPage> createState() => _BExportPageState();
}

class _BExportPageState extends State<BExportPage> {
  final List<String> _lines = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.autoRun) unawaited(_runAll());
  }

  void _log(String s) {
    debugPrint('B $s');
    if (mounted) setState(() => _lines.add(s));
  }

  // ---------------- 方法 ----------------

  /// 回傳 方法名稱 -> 產生輸出的函式（輸入路徑、輸出路徑）。
  Map<String, Future<void> Function(String inPath, String out)> _methods() {
    final cut = ['-ss', '$kCutStart', '-t', '$kCutLen'];
    return {
      '1 x264 crf18 medium': (i, o) =>
          _ffmpeg([...cut, '-i', i, ..._x264('medium', 18), ..._aac, o]),
      '2a x264 crf18 veryfast': (i, o) =>
          _ffmpeg([...cut, '-i', i, ..._x264('veryfast', 18), ..._aac, o]),
      '2b x264 crf18 slow': (i, o) =>
          _ffmpeg([...cut, '-i', i, ..._x264('slow', 18), ..._aac, o]),
      '2c x264 crf16 medium': (i, o) =>
          _ffmpeg([...cut, '-i', i, ..._x264('medium', 16), ..._aac, o]),
      '2d x264 crf20 medium': (i, o) =>
          _ffmpeg([...cut, '-i', i, ..._x264('medium', 20), ..._aac, o]),
      // 不重新編碼：起點會落在第 2 秒之前最近的關鍵格
      '3 直接複製 -c copy': (i, o) => _ffmpeg([
        ...cut,
        '-i',
        i,
        '-c',
        'copy',
        '-avoid_negative_ts',
        'make_zero',
        o,
      ]),
      '4 混合剪 smart cut': _smartCut,
      '5 硬體編碼 h264_mediacodec': (i, o) async {
        final br = await _videoBitrate(i);
        await _ffmpeg([
          ...cut,
          '-i',
          i,
          '-c:v',
          'h264_mediacodec',
          '-b:v',
          '$br',
          '-pix_fmt',
          'yuv420p',
          ..._aac,
          o,
        ]);
      },
      '6 HEVC x265 crf20 medium': (i, o) => _ffmpeg([
        ...cut,
        '-i',
        i,
        '-c:v',
        'libx265',
        '-preset',
        'medium',
        '-crf',
        '20',
        '-pix_fmt',
        'yuv420p',
        '-tag:v',
        'hvc1',
        ..._aac,
        o,
      ]),
    };
  }

  Future<int> _videoBitrate(String path) async {
    final out = await _ffprobe([
      '-v',
      'error',
      '-select_streams',
      'v:0',
      '-show_entries',
      'stream=bit_rate',
      '-of',
      'default=nw=1:nk=1',
      path,
    ]);
    final br = int.tryParse(out.split('\n').first.trim());
    if (br == null) throw StateError('讀不到原片的影片位元率：「$out」');
    return br;
  }

  Future<double> _rotation(String path) async {
    final out = await _ffprobe([
      '-v',
      'error',
      '-select_streams',
      'v:0',
      '-show_entries',
      'stream_side_data=rotation',
      '-of',
      'default=nw=1:nk=1',
      path,
    ]);
    return double.tryParse(out.split('\n').first.trim()) ?? 0;
  }

  /// 方法 4：第 2 秒到下一個關鍵格之間重新編碼，關鍵格之後直接複製，再接起來；聲音整段重新編碼。
  Future<void> _smartCut(String i, String o) async {
    final end = kCutStart + kCutLen;
    final keys = await _ffprobe([
      '-v',
      'error',
      '-select_streams',
      'v:0',
      '-skip_frame',
      'nokey',
      '-show_entries',
      'frame=pts_time',
      '-of',
      'csv=p=0',
      '-read_intervals',
      '$kCutStart%$end',
      i,
    ]);
    final k = keys
        .split('\n')
        .map((s) => double.tryParse(s.trim()))
        .whereType<double>()
        .where((t) => t >= kCutStart)
        .fold<double?>(null, (a, t) => a == null || t < a ? t : a);
    _log('  smart cut：第 $kCutStart 秒後第一個關鍵格 = ${k ?? '無'} 秒');
    if (k == null || k >= end) {
      // 範圍內沒有關鍵格，只能整段重新編碼
      await _ffmpeg([
        '-ss',
        '$kCutStart',
        '-t',
        '$kCutLen',
        '-i',
        i,
        ..._x264('medium', 18),
        ..._aac,
        o,
      ]);
      return;
    }
    // 暫存檔放 app 自己的暫存資料夾（Movies 不讓 app 放 .txt 之類的非影音檔）
    final dir = Directory.systemTemp.path;
    final base = o.split('/').last.replaceAll('.mp4', '');
    final seg1 = '$dir/${base}_seg1.mp4';
    final seg2 = '$dir/${base}_seg2.mp4';
    final list = '$dir/${base}_list.txt';
    final video = '$dir/${base}_video.mp4';
    final audio = '$dir/${base}_audio.m4a';
    final rot = await _rotation(i);
    // 前段：重新編碼；不自動轉正，讓方向跟後段（直接複製、保留旋轉標記）一致
    await _ffmpeg([
      '-noautorotate',
      '-ss',
      '$kCutStart',
      '-t',
      '${k - kCutStart}',
      '-i',
      i,
      '-an',
      ..._x264('medium', 18),
      seg1,
    ]);
    // 後段：從關鍵格開始直接複製
    await _ffmpeg([
      '-ss',
      '$k',
      '-t',
      '${end - k}',
      '-i',
      i,
      '-an',
      '-c:v',
      'copy',
      seg2,
    ]);
    await File(list).writeAsString("file '$seg1'\nfile '$seg2'\n");
    await _ffmpeg([
      '-f',
      'concat',
      '-safe',
      '0',
      '-i',
      list,
      '-c',
      'copy',
      video,
    ]);
    await _ffmpeg([
      '-ss',
      '$kCutStart',
      '-t',
      '$kCutLen',
      '-i',
      i,
      '-vn',
      ..._aac,
      audio,
    ]);
    // 合併影像和聲音，並把原片的旋轉標記補回去
    await _ffmpeg([
      '-display_rotation',
      '$rot',
      '-i',
      video,
      '-i',
      audio,
      '-map',
      '0:v',
      '-map',
      '1:a',
      '-c',
      'copy',
      o,
    ]);
    for (final f in [seg1, seg2, list, video, audio]) {
      final file = File(f);
      if (file.existsSync()) file.deleteSync();
    }
  }

  // ---------------- 量測 ----------------

  Future<String> _probe(String path) => _ffprobe([
    '-v',
    'error',
    '-show_entries',
    'format=duration:stream=codec_name,width,height,pix_fmt,r_frame_rate:stream_side_data=rotation',
    '-of',
    'compact=p=0',
    path,
  ]).then((s) => s.replaceAll('\n', ' ; ')); // 印成一行，logcat 才不會漏掉

  /// 和原片同一段（第 2～5 秒，自動轉正後）比 SSIM 和 PSNR。
  Future<String> _quality(String original, String out) async {
    final logs = await _ffmpeg([
      '-ss',
      '$kCutStart',
      '-t',
      '$kCutLen',
      '-i',
      original,
      '-i',
      out,
      '-lavfi',
      '[0:v]setpts=PTS-STARTPTS,split[r1][r2];'
          '[1:v]setpts=PTS-STARTPTS,split[d1][d2];'
          '[d1][r1]ssim;[d2][r2]psnr',
      '-f',
      'null',
      '-',
    ]);
    final ssim = RegExp(r'SSIM .*All:([0-9.]+)').firstMatch(logs)?.group(1);
    final psnr = RegExp(r'PSNR .*average:([0-9.inf]+)')
        .firstMatch(logs)
        ?.group(1);
    if (ssim == null || psnr == null) {
      throw StateError('找不到 SSIM／PSNR 結果，完整輸出：\n$logs');
    }
    return 'SSIM=$ssim PSNR=${psnr}dB';
  }

  // ---------------- 自動測試 ----------------

  Future<void> _runAll() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _lines.clear();
    });
    _log('auto start');
    try {
      final outDir = Directory(kBOutDir);
      if (outDir.existsSync()) outDir.deleteSync(recursive: true);
      outDir.createSync(recursive: true);
      final methods = _methods();
      var clipNo = 0;
      for (final clip in kBClips.entries) {
        clipNo++;
        if (!File(clip.value).existsSync()) {
          _log('略過 ${clip.key}（${clip.value} 不存在）');
          continue;
        }
        _log('${clip.key} 原片：${await _probe(clip.value)}');
        var mNo = 0;
        for (final m in methods.entries) {
          mNo++;
          final out = '$kBOutDir/c${clipNo}_m$mNo.mp4';
          try {
            final watch = Stopwatch()..start();
            await m.value(clip.value, out);
            watch.stop();
            final sec = (watch.elapsedMilliseconds / 1000).toStringAsFixed(2);
            final mb = (File(out).lengthSync() / 1024 / 1024).toStringAsFixed(
              2,
            );
            final q = await _quality(clip.value, out);
            _log(
              '${clip.key} | ${m.key} | $sec 秒 | $mb MB | $q | ${out.split('/').last}',
            );
            _log('  ffprobe：${await _probe(out)}');
          } catch (e, st) {
            _log('${clip.key} | ${m.key} | 失敗：$e\n$st');
          }
        }
      }
    } catch (e, st) {
      _log('錯誤：$e\n$st');
    }
    _log('done');
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('實驗 B：FFmpeg 匯出')),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton(
                onPressed: _busy ? null : _runAll,
                child: Text(_busy ? '執行中…' : '自動跑全部（結果也在 logcat）'),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [for (final l in _lines) SelectableText(l)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
