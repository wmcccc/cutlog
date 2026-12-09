/// 真的相機：用官方 `camera` 套件做出 [CameraDevice]。
/// 這裡只負責把呼叫轉給套件；順序、中斷的規則在 `camera_session.dart`。
library;

import 'dart:async';

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart'
    show CameraErrorEvent, CameraPlatform;
import 'package:flutter/widgets.dart';

import 'camera_device.dart';

/// 錄影設定。固定成多少由 R1 實驗決定（`specs/02-recording.md`）。
class RecordingSettings {
  const RecordingSettings({
    required this.resolution,
    this.fps,
    this.videoBitrate,
  });

  final ResolutionPreset resolution;

  /// 沒指定就用相機預設。
  final int? fps;

  /// 每秒幾個 bit；沒指定就用相機預設。
  final int? videoBitrate;
}

const _directions = {
  CameraLens.back: CameraLensDirection.back,
  CameraLens.front: CameraLensDirection.front,
};

class PluginCameraDevice implements CameraDevice {
  PluginCameraDevice(this.settings);

  final RecordingSettings settings;

  @override
  Future<Set<CameraLens>> lenses() async {
    final cameras = await availableCameras();
    return {
      for (final MapEntry(key: lens, value: direction) in _directions.entries)
        if (cameras.any((c) => c.lensDirection == direction)) lens,
    };
  }

  @override
  Future<CameraHandle> open(CameraLens lens) async {
    final cameras = await availableCameras();
    final description = cameras.firstWhere(
      (c) => c.lensDirection == _directions[lens],
      orElse: () =>
          throw CameraException('lensNotFound', '找不到 ${lens.name} 鏡頭'),
    );
    final controller = CameraController(
      description,
      settings.resolution,
      fps: settings.fps,
      videoBitrate: settings.videoBitrate,
      // 開聲音：沒有麥克風權限時，開相機就會失敗，不會默默錄成沒聲音
      enableAudio: true,
    );
    try {
      await controller.initialize();
      return _PluginCameraHandle(
        controller,
        await controller.getMinZoomLevel(),
        await controller.getMaxZoomLevel(),
      );
    } catch (error) {
      try {
        await controller.dispose();
      } catch (disposeError, stack) {
        debugPrint('關相機失敗：$disposeError\n$stack');
      }
      if (error is CameraException) {
        // 錯誤碼見 camera_android_camerax 的 CameraPermissionsManager
        final missing = switch (error.code) {
          'CameraAccessDenied' => CameraPermission.camera,
          'AudioAccessDenied' => CameraPermission.microphone,
          _ => null,
        };
        if (missing != null) {
          throw CameraPermissionException(
            missing,
            '${error.code}：${error.description}',
          );
        }
      }
      rethrow;
    }
  }
}

class _PluginCameraHandle implements CameraHandle {
  _PluginCameraHandle(this._controller, this.minZoom, this.maxZoom) {
    // 不用 `value.errorDescription`：套件只認第一個錯誤，
    // 第一個若是「變焦被取消」，後面真的出錯就再也收不到
    _errorSubscription = CameraPlatform.instance
        .onCameraError(_controller.cameraId)
        .listen(_onPlatformError);
  }

  final CameraController _controller;
  final _errors = StreamController<String>.broadcast();
  StreamSubscription<CameraErrorEvent>? _errorSubscription;
  bool _reported = false;

  /// 正在變焦的呼叫數。
  int _zooming = 0;

  /// 只在第一次看到錯誤時通知（相機出錯後會被關掉）。
  void _onPlatformError(CameraErrorEvent event) {
    final description = event.description;
    if (_zooming > 0 && description.contains('CancellationException')) {
      // 套件在變焦被取消時，不丟例外而是把它塞進錯誤串流（見 camera_android_camerax
      // 的 setZoomLevel）。手機實測：錄影中放開手指，CameraX 重建工作階段時會取消
      // 還在做的變焦，相機本身沒壞。只在變焦進行中才這樣處理，其他一律算出錯。
      debugPrint('變焦被取消（不算相機出錯）：$description');
      return;
    }
    if (_reported) return;
    _reported = true;
    _errors.add(description);
  }

  @override
  Stream<String> get errors => _errors.stream;

  @override
  final double minZoom;

  @override
  final double maxZoom;

  @override
  Future<void> setZoom(double zoom) async {
    _zooming++;
    try {
      await _controller.setZoomLevel(zoom);
    } finally {
      // 套件的錯誤通知晚一點才送到，所以多撐一個事件迴圈再算變焦結束
      Timer.run(() => _zooming--);
    }
  }

  @override
  Future<void> startRecording() => _controller.startVideoRecording();

  @override
  Future<String> stopRecording() async =>
      (await _controller.stopVideoRecording()).path;

  @override
  Widget buildPreview() => CameraPreview(_controller);

  @override
  Future<void> close() async {
    // 先不聽：自己關相機時套件的狀態變化不算「相機出錯」
    await _errorSubscription?.cancel();
    await _errors.close();
    await _controller.dispose();
  }
}
