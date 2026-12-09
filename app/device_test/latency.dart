// 手機上的延遲實驗：R3（按下到開始錄、放開到停止）。
// 打包：flutter build apk --release --target device_test/latency.dart
// 後鏡頭（或前鏡頭）對著顯示「毫秒時鐘」的電腦螢幕，按按鈕後全自動跑完。
// 影片裡每一格都拍到當時的時鐘，跟 log 記的按下／放開時間比，就知道延遲。
// 「按下／放開」是程式自己模擬的，不含手指碰螢幕到程式收到的時間（每種做法一樣）。
// 影片存到 Movies/cutlog-r3/，log 每行開頭是 CUTLOG_LAT，時間是手機的毫秒時間。
// ignore_for_file: avoid_print

import 'dart:io';

import 'package:app/media/ffmpeg_kit_runner.dart';
import 'package:app/media/gallery_saver.dart';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

const album = 'cutlog-r3';

/// 每種做法、每種按住時間連續跑幾次。
const trials = 10;

/// 短按、長按。短按故意比「開始錄」的時間（約 0.46 秒）短。
const holds = [Duration(milliseconds: 300), Duration(seconds: 3)];

/// 打開相機後先等一下，讓曝光、對焦穩定。
const settleTime = Duration(seconds: 2);

/// 兩次之間的空檔（連按的穩定度）。
const gap = Duration(seconds: 1);

/// 做法 3 暫停著、做法 4 錄著等使用者按下的時間。
const idleBeforePress = Duration(seconds: 3);

/// 做法 4 放開後多錄一點，才看得出剪點之後還有畫面。
const tailAfterRelease = Duration(seconds: 1);

enum Method {
  /// 按下才開始錄。
  m1,

  /// 先開始錄、馬上暫停，按下時繼續。
  m3,

  /// 一直在錄，只記按下、放開的時間。
  m4,
}

void log(String message) {
  for (final line in message.split('\n')) {
    print('CUTLOG_LAT $line');
  }
}

int now() => DateTime.now().millisecondsSinceEpoch;

void main() => runApp(const MaterialApp(home: LatencyExperiment()));

class LatencyExperiment extends StatefulWidget {
  const LatencyExperiment({super.key});

  @override
  State<LatencyExperiment> createState() => _LatencyExperimentState();
}

class _LatencyExperimentState extends State<LatencyExperiment>
    with WidgetsBindingObserver {
  CameraController? _controller;
  String _status = '把鏡頭對好電腦螢幕上的時鐘，再按下面的按鈕';
  bool _busy = false;

  /// app 離開前景過：之後的數字不能用，整輪停掉。
  bool _interrupted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_busy && state != AppLifecycleState.resumed) {
      _interrupted = true;
      log('INTERRUPTED ${state.name} ${now()}');
    }
  }

  void _show(String status) {
    log(status);
    if (mounted) setState(() => _status = status);
  }

  Future<CameraController> _open(CameraLensDirection direction) async {
    final cameras = await availableCameras();
    final controller = CameraController(
      cameras.firstWhere((c) => c.lensDirection == direction),
      // R1 定案的設定
      ResolutionPreset.veryHigh,
      fps: 30,
      enableAudio: true,
    );
    try {
      await controller.initialize();
    } catch (_) {
      await controller.dispose();
      rethrow;
    }
    if (mounted) setState(() => _controller = controller);
    await Future<void>.delayed(settleTime);
    return controller;
  }

  Future<void> _close() async {
    final controller = _controller;
    if (controller == null) return;
    if (mounted) setState(() => _controller = null);
    try {
      await controller.dispose();
    } catch (e, stack) {
      log('FAIL 關相機\n$e\n$stack');
    }
  }

  Future<void> _run(CameraLensDirection direction) async {
    setState(() => _busy = true);
    _interrupted = false;
    var done = 0;
    var failed = 0;
    const total = trials * 2 * 3; // 次數 × 按住時間 × 做法
    log('RUN ${direction.name} ${now()}');
    // 「對準用」開的是後鏡頭，先關掉，才不會拿它量前鏡頭
    await _close();
    for (final method in Method.values) {
      for (final hold in holds) {
        for (var i = 1; i <= trials; i++) {
          if (_interrupted || !mounted) break;
          final label =
              'r3-${direction.name}-${method.name}'
              '-h${hold.inMilliseconds}-$i';
          try {
            final controller = _controller ?? await _open(direction);
            _show('$label（${done + failed + 1}/$total）');
            await _trial(label, controller, method, hold);
            done++;
          } catch (e, stack) {
            failed++;
            log('FAIL $label\n$e\n$stack');
            // 相機狀態不明（可能還在錄），關掉，下一次重開
            await _close();
          }
          await Future<void>.delayed(gap);
        }
      }
    }
    await _close();
    _show(
      'DONE ${direction.name}：成功 $done、失敗 $failed、共 $total'
      '${_interrupted ? '（中途離開前景，已停止）' : ''}',
    );
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _trial(
    String label,
    CameraController camera,
    Method method,
    Duration hold,
  ) async {
    int? startCall, startDone, press, resumeDone;
    if (method != Method.m1) {
      startCall = now();
      await camera.startVideoRecording();
      startDone = now();
      if (method == Method.m3) await camera.pauseVideoRecording();
      await Future<void>.delayed(idleBeforePress);
    }

    // 按下
    press = now();
    Future<void>? starting;
    Object? startError;
    StackTrace? startStack;
    if (method != Method.m4) {
      final action = method == Method.m1
          ? camera.startVideoRecording()
          : camera.resumeVideoRecording();
      if (method == Method.m1) startCall = press;
      // 先接住錯誤：按住的時間還沒到就失敗，也不能漏掉
      starting = action.then(
        (_) {
          if (method == Method.m1) {
            startDone = now();
          } else {
            resumeDone = now();
          }
        },
        onError: (Object e, StackTrace s) {
          startError = e;
          startStack = s;
        },
      );
    }
    await Future<void>.delayed(hold);

    // 放開。相機還沒開始完就放開時，跟正式的狀態機一樣：等開始完馬上停
    final release = now();
    await starting;
    if (startError != null) {
      Error.throwWithStackTrace(startError!, startStack!);
    }
    if (method == Method.m4) await Future<void>.delayed(tailAfterRelease);
    final stopCall = now();
    final file = await camera.stopVideoRecording();
    final stopDone = now();

    log(
      'TIME $label startCall=$startCall startDone=$startDone '
      'press=$press resumeDone=$resumeDone release=$release '
      'stopCall=$stopCall stopDone=$stopDone',
    );
    await _probeAndSave(label, file.path);
  }

  Future<void> _probeAndSave(String label, String path) async {
    final probe = await FfmpegKitRunner().runFfprobe([
      '-v', 'error', //
      '-show_entries',
      'format=duration,size'
          ':stream=codec_type,width,height,nb_frames,start_time,duration'
          ':stream_side_data=rotation',
      '-of', 'compact', path,
    ]);
    log(
      'PROBE $label${probe.success ? '' : '（失敗）'} '
      '${probe.output.trim().replaceAll('\n', ' ; ')}',
    );

    final named = await File(path)
        .rename('${File(path).parent.path}/$label-${now()}.mp4');
    final location = await MediaStoreGalleryWriter().putVideo(
      named.path,
      album: album,
    );
    log('SAVED $label $location');
    await named.delete();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: controller != null
                    ? CameraPreview(controller)
                    : const Text('相機沒開'),
              ),
            ),
            Padding(padding: const EdgeInsets.all(8), child: Text(_status)),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _run(CameraLensDirection.back),
                  child: const Text('量後鏡頭'),
                ),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _run(CameraLensDirection.front),
                  child: const Text('量前鏡頭'),
                ),
                OutlinedButton(
                  onPressed: _busy ? null : _preview,
                  child: const Text('對準用'),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  /// 架手機時先看得到後鏡頭畫面；開始量的時候會重開。
  Future<void> _preview() async {
    setState(() => _busy = true);
    try {
      await _close();
      await _open(CameraLensDirection.back);
      _show('這是後鏡頭畫面；對好後按「量後鏡頭」');
    } catch (e, stack) {
      log('FAIL 對準用\n$e\n$stack');
      _show('開相機失敗：$e');
    }
    if (mounted) setState(() => _busy = false);
  }
}
