import 'dart:async';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 假的 `camera` 套件底層：讓真的相機程式可以在電腦上測。
///
/// [errors] 的鍵跟 [calls] 裡記的字串第一個字一樣（例如 `initialize`）。
class FakeCameraPlatform extends CameraPlatform {
  List<CameraDescription> cameras = [
    description('0', CameraLensDirection.back),
    description('1', CameraLensDirection.front),
  ];

  /// 依序發生過的呼叫。
  final calls = <String>[];

  /// 這個呼叫要丟的例外。
  final errors = <String, Object>{};

  MediaSettings? settings;
  int _nextId = 0;

  static CameraDescription description(
    String name,
    CameraLensDirection direction,
  ) => CameraDescription(
    name: name,
    lensDirection: direction,
    sensorOrientation: 90,
  );

  Future<void> _run(String call) async {
    calls.add(call);
    if (errors[call.split(' ').first] case final e?) throw e;
  }

  @override
  Future<List<CameraDescription>> availableCameras() async {
    await _run('availableCameras');
    return cameras;
  }

  @override
  Future<int> createCameraWithSettings(
    CameraDescription cameraDescription,
    MediaSettings mediaSettings,
  ) async {
    await _run('create ${cameraDescription.name}');
    settings = mediaSettings;
    return ++_nextId;
  }

  @override
  Future<void> initializeCamera(
    int cameraId, {
    ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown,
  }) => _run('initialize $cameraId');

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      Stream.value(
        CameraInitializedEvent(
          cameraId,
          1920,
          1080,
          ExposureMode.auto,
          false,
          FocusMode.auto,
          false,
        ),
      );

  /// 真的套件是一直開著、有錯才通知，所以不能用馬上結束的串流。
  final _cameraErrors = StreamController<CameraErrorEvent>.broadcast();

  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) => _cameraErrors.stream;

  /// 模擬相機自己出錯（例：被別的 app 搶走、鏡頭斷線）。
  void emitError(int cameraId, String description) =>
      _cameraErrors.add(CameraErrorEvent(cameraId, description));

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      Stream.value(
        const DeviceOrientationChangedEvent(DeviceOrientation.portraitUp),
      );

  @override
  Future<double> getMinZoomLevel(int cameraId) async {
    await _run('minZoom $cameraId');
    return 0.6;
  }

  @override
  Future<double> getMaxZoomLevel(int cameraId) async {
    await _run('maxZoom $cameraId');
    return 9.98;
  }

  @override
  Future<void> setZoomLevel(int cameraId, double zoom) async {
    await _run('zoom $cameraId $zoom');
    // 真的套件：變焦被取消時，不丟例外，而是把訊息塞進相機錯誤串流
    if (zoomCancelledMessage case final message?) emitError(cameraId, message);
  }

  /// 設了就模擬「變焦被取消」：每次變焦都會送出這個錯誤訊息。
  String? zoomCancelledMessage;

  @override
  Future<void> lockCaptureOrientation(
    int cameraId,
    DeviceOrientation orientation,
  ) => _run('lock $cameraId ${orientation.name}');

  @override
  Future<void> startVideoCapturing(VideoCaptureOptions options) =>
      _run('start ${options.cameraId}');

  @override
  Future<XFile> stopVideoRecording(int cameraId) async {
    await _run('stop $cameraId');
    return XFile('/cache/REC123.mp4');
  }

  @override
  Widget buildPreview(int cameraId) =>
      SizedBox(key: ValueKey('preview:$cameraId'));

  @override
  Future<void> dispose(int cameraId) => _run('dispose $cameraId');
}
