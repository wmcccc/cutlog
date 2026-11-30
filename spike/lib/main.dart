// 實驗 A：匯入影片並預覽（spike，可丟掉，不搬進正式程式）
// 第五版（兩段式縮圖）：
//   第一段：每 4 秒挑一個時間點，各抽 1 張（4 個同時跑），很快就能拖。
//   第二段：第一段完成後，背景用 CPU 解碼抽成每秒 5 張，完成後自動換成密的。
// 依據：測速發現硬體解碼 h264_mediacodec 比 CPU 慢，整支影片解碼才是瓶頸（見 PLAN.md）。
// 拖動時顯示縮圖、不送 seekTo，放手後才真正跳轉。
// （第三版 scrubbing mode 在 git commit 322ea0d，可回頭比較。）
import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import 'a2_transition.dart';
import 'b_export.dart';

/// 每秒抽幾張縮圖、縮圖高度（px）。
const int _thumbFps = 5;

/// 第一段（稀疏縮圖）每隔幾秒一張。
const int _coarseStepSeconds = 4;
const int _thumbHeight = 480;

void main() {
  runApp(const SpikeApp());
}

class SpikeApp extends StatelessWidget {
  const SpikeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'cutlog spike A',
      theme: ThemeData(colorSchemeSeed: Colors.deepPurple),
      // 用 `am start ... --es route /a2auto` 啟動時，直接進 A2 並自動跑測試
      home: switch (PlatformDispatcher.instance.defaultRouteName) {
        '/a2auto' => const A2Page(autoRun: true),
        '/bauto' => const BExportPage(autoRun: true),
        _ => const HomePage(),
      },
    );
  }
}

/// 首頁：選要進哪個實驗。
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('cutlog spike')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const PreviewPage()),
              ),
              child: const Text('實驗 A：匯入與拖動預覽'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => const A2Page())),
              child: const Text('實驗 A2：轉場預覽'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const BExportPage()),
              ),
              child: const Text('實驗 B：FFmpeg 匯出'),
            ),
          ],
        ),
      ),
    );
  }
}

class PreviewPage extends StatefulWidget {
  const PreviewPage({super.key});

  @override
  State<PreviewPage> createState() => _PreviewPageState();
}

class _PreviewPageState extends State<PreviewPage> {
  final ImagePicker _picker = ImagePicker();
  VideoPlayerController? _controller;

  // 拖動拉桿時，拉桿顯示手指的位置，不是播放器目前的位置
  bool _dragging = false;
  double _dragMs = 0;
  bool _wasPlayingBeforeDrag = false;

  // 縮圖：存在暫存資料夾。稀疏的叫 c0.jpg、c1.jpg…；密的叫 f_0001.jpg…
  Directory? _thumbDir;
  int _coarseCount = 0; // 第一段張數
  int _fineCount = 0; // 第二段張數（0 表示還沒完成）
  String _stage = '尚未開始'; // 給你看的狀態
  double? _coarseSeconds; // 第一段花了幾秒
  double? _fineSeconds; // 第二段花了幾秒
  int _extractToken = 0; // 換影片時讓舊的抽圖作廢

  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_runBenchmarkIfPresent());
    unawaited(_autoOpenIfPresent());
  }

  /// 驗證用：/sdcard/Movies/auto.mp4 存在時，啟動就自動打開，並把兩段耗時印到 logcat（AUTO 開頭）。
  Future<void> _autoOpenIfPresent() async {
    const path = '/storage/emulated/0/Movies/auto.mp4';
    try {
      if (!File(path).existsSync()) return;
      debugPrint('AUTO open $path');
      await _open(path);
      // _open 會等第二段做完才回來
      debugPrint(
        'AUTO 第一段 $_coarseSeconds 秒 $_coarseCount 張；'
        '第二段 $_fineSeconds 秒 $_fineCount 張；狀態 $_stage；錯誤 ${_error ?? '無'}',
      );
    } catch (e, st) {
      debugPrint('AUTO 失敗：$e\n$st');
    }
  }

  // ---- 測試模式（量縮圖各種做法花多久）----
  // 影片放在 /sdcard/Movies（需要 READ_MEDIA_VIDEO 權限）；有這個檔才會跑，沒有就維持正常畫面。
  // 結果用 debugPrint 印到 logcat，每行開頭是 BENCH。
  static const String _benchVideo = '/storage/emulated/0/Movies/bench.mp4';

  Future<void> _runBenchmarkIfPresent() async {
    final video = File(_benchVideo);
    try {
      debugPrint('BENCH check file=${video.existsSync()}');
      if (!video.existsSync()) return;
    } catch (err, st) {
      debugPrint('BENCH 檢查測試影片失敗：$err\n$st');
      return;
    }
    debugPrint('BENCH start video=$_benchVideo size=${video.lengthSync()}');
    final dir = Directory(
      '${Directory.systemTemp.path}/cutlog_bench_${DateTime.now().microsecondsSinceEpoch}',
    );
    final v = _benchVideo;
    final jpg = '${dir.path}/t_%04d.jpg';
    // 第二輪：第一輪發現「整支影片都要解碼」才是瓶頸，所以這輪測少解碼的做法。
    // 名稱 -> (指令清單, 是否同時跑)
    final variants = <String, ({List<List<String>> cmds, bool parallel})>{
      'H 硬體解碼 完整每秒5張 480px（第四版做法，對照你測到的13秒）': (
        cmds: [
          [
            '-c:v',
            'h264_mediacodec',
            '-i',
            v,
            '-vf',
            'fps=5,scale=-2:480',
            '-q:v',
            '4',
            jpg,
          ],
        ],
        parallel: false,
      ),
      'A CPU解碼 完整每秒5張 480px': (
        cmds: [
          ['-i', v, '-vf', 'fps=5,scale=-2:480', '-q:v', '4', jpg],
        ],
        parallel: false,
      ),
      'B CPU解碼 只解關鍵格 480px': (
        cmds: [
          [
            '-skip_frame',
            'nokey',
            '-i',
            v,
            '-vf',
            'scale=-2:480',
            '-fps_mode',
            'vfr',
            '-q:v',
            '4',
            jpg,
          ],
        ],
        parallel: false,
      ),
      'C CPU解碼 切4段同時跑 每秒5張 480px': (
        cmds: [
          for (var i = 0; i < 4; i++)
            [
              '-ss',
              '${i * 40}',
              '-t',
              '40',
              '-i',
              v,
              '-vf',
              'fps=5,scale=-2:480',
              '-q:v',
              '4',
              '${dir.path}/p${i}_%04d.jpg',
            ],
        ],
        parallel: true,
      ),
      'D CPU解碼 40個時間點各跳過去抽1張（依序）': (
        cmds: [
          for (var i = 0; i < 40; i++)
            [
              '-ss',
              '${i * 4}',
              '-i',
              v,
              '-frames:v',
              '1',
              '-vf',
              'scale=-2:480',
              '-q:v',
              '4',
              '${dir.path}/s$i.jpg',
            ],
        ],
        parallel: false,
      ),
      'E CPU解碼 40個時間點各抽1張（4個同時跑）': (
        cmds: [
          for (var i = 0; i < 40; i++)
            [
              '-ss',
              '${i * 4}',
              '-i',
              v,
              '-frames:v',
              '1',
              '-vf',
              'scale=-2:480',
              '-q:v',
              '4',
              '${dir.path}/s$i.jpg',
            ],
        ],
        parallel: true,
      ),
    };
    for (final e in variants.entries) {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      await dir.create(recursive: true);
      final watch = Stopwatch()..start();
      try {
        Future<String?> runOne(List<String> args) async {
          final session = await FFmpegKit.executeWithArguments(['-y', ...args]);
          final code = await session.getReturnCode();
          if (ReturnCode.isSuccess(code)) return null;
          return 'code=$code\n${await session.getAllLogsAsString()}';
        }

        final errors = <String>[];
        if (e.value.parallel) {
          // 一次最多 4 個同時跑
          final queue = [...e.value.cmds];
          Future<void> worker() async {
            while (queue.isNotEmpty) {
              final err = await runOne(queue.removeAt(0));
              if (err != null) errors.add(err);
            }
          }

          await Future.wait([for (var i = 0; i < 4; i++) worker()]);
        } else {
          for (final c in e.value.cmds) {
            final err = await runOne(c);
            if (err != null) errors.add(err);
          }
        }
        watch.stop();
        final n = dir.listSync().whereType<File>().length;
        debugPrint(
          'BENCH ${e.key} => ${(watch.elapsedMilliseconds / 1000).toStringAsFixed(2)} 秒, '
          '${errors.isEmpty ? '成功' : '失敗 ${errors.length} 個'}, 輸出 $n 張',
        );
        if (errors.isNotEmpty) debugPrint('BENCH 完整輸出：\n${errors.first}');
      } catch (err, st) {
        debugPrint('BENCH ${e.key} => 例外：$err\n$st');
      }
    }
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    debugPrint('BENCH done');
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  /// 跑一個 FFmpeg 指令；失敗就丟出含完整輸出的錯誤。
  Future<void> _ffmpeg(List<String> args) async {
    final session = await FFmpegKit.executeWithArguments(['-y', ...args]);
    final code = await session.getReturnCode();
    if (!ReturnCode.isSuccess(code)) {
      final logs = await session.getAllLogsAsString();
      final stack = await session.getFailStackTrace();
      throw StateError(
        'FFmpeg 回傳碼：$code\n指令：${args.join(' ')}\n'
        '--- 完整輸出 ---\n$logs\n--- stack ---\n$stack',
      );
    }
  }

  /// 兩段式抽縮圖（CPU 解碼）。失敗時把完整錯誤顯示在畫面上。
  Future<void> _extractThumbs(String videoPath, Duration duration) async {
    final token = ++_extractToken;
    final old = _thumbDir;
    final dir = Directory(
      '${Directory.systemTemp.path}/cutlog_thumbs_${DateTime.now().microsecondsSinceEpoch}',
    );
    await dir.create(recursive: true);
    if (!mounted) return;
    setState(() {
      _thumbDir = dir;
      _coarseCount = 0;
      _fineCount = 0;
      _coarseSeconds = null;
      _fineSeconds = null;
      _stage = '第一段：抽稀疏縮圖中…';
    });
    if (old != null && old.existsSync()) old.deleteSync(recursive: true);

    try {
      // ---- 第一段：每 _coarseStepSeconds 秒一個時間點，各抽 1 張，4 個同時跑 ----
      final total = (duration.inMilliseconds / 1000).ceil();
      final times = <int>[
        for (var t = 0; t < total; t += _coarseStepSeconds) t,
      ];
      final queue = [for (var i = 0; i < times.length; i++) i];
      final watch = Stopwatch()..start();
      Future<void> worker() async {
        while (queue.isNotEmpty && token == _extractToken) {
          final i = queue.removeAt(0);
          await _ffmpeg([
            '-ss',
            '${times[i]}',
            '-i',
            videoPath,
            '-frames:v',
            '1',
            '-vf',
            'scale=-2:$_thumbHeight',
            '-q:v',
            '4',
            '${dir.path}/c$i.jpg',
          ]);
        }
      }

      await Future.wait([for (var i = 0; i < 4; i++) worker()]);
      if (!mounted || token != _extractToken) return;
      final coarse = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.uri.pathSegments.last.startsWith('c'))
          .length;
      setState(() {
        _coarseCount = times.length;
        _coarseSeconds = watch.elapsedMilliseconds / 1000;
        _stage = '第二段：背景補密縮圖中…（目前先用稀疏的，共 $coarse 張）';
      });

      // ---- 第二段：CPU 解碼，每秒 _thumbFps 張 ----
      watch
        ..reset()
        ..start();
      await _ffmpeg([
        '-i',
        videoPath,
        '-vf',
        'fps=$_thumbFps,scale=-2:$_thumbHeight',
        '-q:v',
        '4',
        '${dir.path}/f_%04d.jpg',
      ]);
      if (!mounted || token != _extractToken) return;
      final fine = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.uri.pathSegments.last.startsWith('f_'))
          .length;
      setState(() {
        _fineCount = fine;
        _fineSeconds = watch.elapsedMilliseconds / 1000;
        _stage = '完成';
      });
    } catch (e, st) {
      if (!mounted || token != _extractToken) return;
      setState(() {
        _stage = '失敗';
        _error = '抽縮圖失敗：\n$e\n$st';
      });
    }
  }

  /// 拖到第 ms 毫秒時要顯示的縮圖檔：密的完成了用密的，否則用最近的稀疏的。
  File? _thumbAt(double ms) {
    final dir = _thumbDir;
    if (dir == null) return null;
    if (_fineCount > 0) {
      final index = (ms / 1000 * _thumbFps).floor() + 1;
      final clamped = index.clamp(1, _fineCount);
      return File('${dir.path}/f_${clamped.toString().padLeft(4, '0')}.jpg');
    }
    if (_coarseCount > 0) {
      final index = (ms / 1000 / _coarseStepSeconds).round().clamp(
        0,
        _coarseCount - 1,
      );
      final f = File('${dir.path}/c$index.jpg');
      // 第一段還在跑時，這張可能還沒好；沒好就先不蓋圖，讓影片畫面顯示
      return f.existsSync() ? f : null;
    }
    return null;
  }

  Future<void> _pickVideo() async {
    try {
      final XFile? file = await _picker.pickVideo(source: ImageSource.gallery);
      if (file == null) return; // 使用者按返回，沒選
      await _open(file.path);
    } catch (e, st) {
      // 規定：失敗要顯示完整錯誤，不要藏起來
      if (!mounted) return;
      setState(() => _error = '選影片失敗：\n$e\n$st');
    }
  }

  Future<void> _open(String path) async {
    final old = _controller;
    final controller = VideoPlayerController.file(File(path));
    controller.addListener(_onTick);
    try {
      await controller.initialize();
    } catch (e, st) {
      controller.removeListener(_onTick);
      await controller.dispose();
      if (!mounted) return;
      setState(() => _error = '開啟影片失敗：\n路徑：$path\n$e\n$st');
      return;
    }
    if (!mounted) {
      await controller.dispose();
      return;
    }
    setState(() {
      _controller = controller;
      _error = null;
    });
    old?.removeListener(_onTick);
    await old?.dispose();
    await controller.play();
    await _extractThumbs(path, controller.value.duration);
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  Future<void> _seekTo(double ms) async {
    final c = _controller;
    if (c == null) return;
    try {
      await c.seekTo(Duration(milliseconds: ms.round()));
    } catch (e, st) {
      if (!mounted) return;
      setState(() => _error = '跳轉失敗：\n$e\n$st');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Scaffold(
      appBar: AppBar(title: const Text('實驗 A：匯入與預覽')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(onPressed: _pickVideo, child: const Text('選影片')),
              const SizedBox(height: 12),
              if (_error != null)
                SelectableText(
                  _error!,
                  style: const TextStyle(color: Colors.red),
                ),
              if (c != null) ..._playerSection(c),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _playerSection(VideoPlayerController c) {
    final value = c.value;
    final durationMs = value.duration.inMilliseconds.toDouble();
    final positionMs = value.position.inMilliseconds.toDouble();
    final sliderValue = (_dragging ? _dragMs : positionMs).clamp(
      0.0,
      durationMs,
    );

    return [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: AspectRatio(
            aspectRatio: value.aspectRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                VideoPlayer(c),
                if (_dragging && _thumbAt(_dragMs) != null)
                  Image.file(
                    _thumbAt(_dragMs)!,
                    fit: BoxFit.cover,
                    gaplessPlayback: true, // 換圖時不要閃白
                  ),
              ],
            ),
          ),
        ),
      ),
      Row(
        children: [
          IconButton(
            icon: Icon(value.isPlaying ? Icons.pause : Icons.play_arrow),
            onPressed: () => value.isPlaying ? c.pause() : c.play(),
          ),
          Expanded(
            child: Slider(
              min: 0,
              max: durationMs,
              value: sliderValue,
              onChangeStart: (v) async {
                _wasPlayingBeforeDrag = value.isPlaying;
                setState(() {
                  _dragging = true;
                  _dragMs = v;
                });
                await c.pause();
              },
              // 拖動中只換縮圖，不送跳轉
              onChanged: (v) => setState(() => _dragMs = v),
              // 放手（或手勢被取消）：才真正跳轉，再恢復播放
              onChangeEnd: (v) async {
                await _seekTo(v);
                if (!mounted) return;
                setState(() => _dragging = false);
                if (_wasPlayingBeforeDrag) await c.play();
              },
            ),
          ),
        ],
      ),
      Text(
        '位置 ${(sliderValue / 1000).toStringAsFixed(2)} / '
        '${(durationMs / 1000).toStringAsFixed(2)} 秒',
      ),
      const SizedBox(height: 8),
      Text(
        'video_player 回報的 size：${value.size.width.toInt()} × '
        '${value.size.height.toInt()}\n'
        'aspectRatio：${value.aspectRatio.toStringAsFixed(3)}\n'
        '縮圖狀態：$_stage\n'
        '第一段（每 $_coarseStepSeconds 秒 1 張）：'
        '${_coarseSeconds?.toStringAsFixed(2) ?? '—'} 秒，$_coarseCount 張\n'
        '第二段（每秒 $_thumbFps 張）：'
        '${_fineSeconds?.toStringAsFixed(2) ?? '—'} 秒，$_fineCount 張',
      ),
    ];
  }
}
