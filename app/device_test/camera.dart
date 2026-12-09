// 手機上的相機實驗：R1（畫質設定）、R7（前鏡頭鏡像），順便記開始／停止花的時間。
// 打包：flutter build apk --release --target device_test/camera.dart
// 畫面上按「錄後鏡頭」或「錄前鏡頭」，四組設定各錄 8 秒。
// 影片存到 Movies/cutlog-r1/，ffprobe 結果印在 logcat，每行開頭是 CUTLOG_CAM。
// 相機底層看 pubspec：有 camera_android 就是 Camera2，沒有就是 CameraX；
// 實際用的是哪個，看 log 的 IMPL 那行和影片檔名。
// ignore_for_file: avoid_print

import 'dart:io';

import 'package:app/media/camera_device.dart';
import 'package:app/media/camera_session.dart';
import 'package:app/media/ffmpeg_kit_runner.dart';
import 'package:app/media/gallery_saver.dart';
import 'package:app/media/plugin_camera_device.dart';
import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show DeviceOrientation;

const album = 'cutlog-r1';
const recordTime = Duration(seconds: 8);

/// 打開相機後先等一下，讓曝光、對焦穩定。
const settleTime = Duration(seconds: 2);

/// R1 方法 1～4。20 Mbps 是系統相機 1080p60 測試影片量到的值。
const configs = {
  'm1-1080p30': RecordingSettings(
    resolution: ResolutionPreset.veryHigh,
    fps: 30,
  ),
  'm2-1080p60': RecordingSettings(
    resolution: ResolutionPreset.veryHigh,
    fps: 60,
  ),
  'm3-1080p60-20M': RecordingSettings(
    resolution: ResolutionPreset.veryHigh,
    fps: 60,
    videoBitrate: 20000000,
  ),
  'm4-max': RecordingSettings(resolution: ResolutionPreset.max),
};

void log(String message) {
  for (final line in message.split('\n')) {
    print('CUTLOG_CAM $line');
  }
}

void main() => runApp(const MaterialApp(home: CameraExperiment()));

class CameraExperiment extends StatefulWidget {
  const CameraExperiment({super.key});

  @override
  State<CameraExperiment> createState() => _CameraExperimentState();
}

class _CameraExperimentState extends State<CameraExperiment> {
  CameraSession? _session;
  String _status = '把鏡頭對好有文字的東西，再按下面的按鈕';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _logCameras();
  }

  /// 實際註冊到的相機底層：`AndroidCamera` 是 Camera2，
  /// `AndroidCameraCameraX` 是 CameraX。release 版類別名稱沒有混淆。
  String get _impl => '${CameraPlatform.instance.runtimeType}';

  Future<void> _logCameras() async {
    log('IMPL $_impl');
    try {
      for (final c in await availableCameras()) {
        log('CAMERA ${c.name} ${c.lensDirection.name} ${c.sensorOrientation}°');
      }
    } catch (e, stack) {
      log('FAIL 列出鏡頭\n$e\n$stack');
    }
  }

  void _show(String status) {
    log(status);
    if (mounted) setState(() => _status = status);
  }

  Future<void> _run(CameraLens lens) async {
    setState(() => _busy = true);
    var failed = 0;
    for (final MapEntry(key: name, value: settings) in configs.entries) {
      final api = _impl == 'AndroidCamera' ? 'camera2' : 'camerax';
      final label = '$api-${lens.name}-$name';
      try {
        await _record(label, lens, settings);
      } catch (e, stack) {
        failed++;
        log('FAIL $label\n$e\n$stack');
      }
    }
    _show('DONE ${lens.name}：失敗 $failed 組');
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _record(
    String label,
    CameraLens lens,
    RecordingSettings settings,
  ) async {
    final session = CameraSession(PluginCameraDevice(settings));
    try {
      _show('開相機 $label');
      await session.open();
      if (session.lens != lens) await session.switchLens();
      if (!mounted) return;
      setState(() => _session = session);
      log('ZOOM $label ${session.minZoom}～${session.maxZoom}');
      await Future<void>.delayed(settleTime);

      final watch = Stopwatch()..start();
      // 這個實驗當時都是直拿錄
      await session.startRecording(DeviceOrientation.portraitUp);
      final startMs = watch.elapsedMilliseconds;
      _show('錄影中 $label（8 秒）');
      await Future<void>.delayed(recordTime);
      watch.reset();
      final path = await session.stopRecording();
      final stopMs = watch.elapsedMilliseconds;
      log('TIME $label 開始 $startMs ms、停止 $stopMs ms');
      log('PATH $label $path');
      await _probeAndSave(label, path);
    } finally {
      if (mounted) setState(() => _session = null);
      await session.close();
    }
  }

  Future<void> _probeAndSave(String label, String path) async {
    final probe = await FfmpegKitRunner().runFfprobe([
      '-v', 'error', //
      '-show_entries',
      'format=duration,size,bit_rate'
          ':stream=codec_name,profile,width,height,pix_fmt,r_frame_rate,'
          'avg_frame_rate,nb_frames,duration,bit_rate,color_transfer,'
          'sample_rate,channels'
          ':stream_side_data=rotation',
      '-of', 'compact', path,
    ]);
    log('PROBE $label${probe.success ? '' : '（失敗）'}\n${probe.output.trim()}');

    // 取一個看得出是哪組的檔名
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final named = await File(path)
        .rename('${File(path).parent.path}/$label-$stamp.mp4');
    final location = await MediaStoreGalleryWriter().putVideo(
      named.path,
      album: album,
    );
    log('SAVED $label $location');
    await named.delete();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: session != null && session.isOpen
                    ? session.buildPreview()
                    : const Text('相機沒開'),
              ),
            ),
            Padding(padding: const EdgeInsets.all(8), child: Text(_status)),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (final lens in CameraLens.values)
                  FilledButton(
                    onPressed: _busy ? null : () => _run(lens),
                    child: Text(lens == CameraLens.back ? '錄後鏡頭' : '錄前鏡頭'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
