import 'dart:async';

import 'package:app/media/camera_device.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:flutter/widgets.dart';

/// 假相機：不碰硬體，記下被叫過什麼；每個動作都能指定失敗或卡住。
///
/// [errors]、[gates] 的鍵跟 [calls] 裡記的字串一樣（例如 `open back`、`stop`）。
class FakeCameraDevice implements CameraDevice {
  FakeCameraDevice({
    this.available = const {CameraLens.back, CameraLens.front},
  });

  Set<CameraLens> available;

  /// 每個鏡頭的變焦範圍。
  final zoomRanges = <CameraLens, (double, double)>{
    CameraLens.back: (1.0, 8.0),
    CameraLens.front: (1.0, 2.0),
  };

  /// 依序發生過的呼叫。
  final calls = <String>[];

  /// 這個呼叫要丟的例外。
  final errors = <String, Object>{};

  /// 這個呼叫要等測試放行才結束。
  final gates = <String, Completer<void>>{};

  final handles = <FakeCameraHandle>[];

  /// 下一次停止錄影回傳的路徑；沒指定就用流水號。
  String? nextPath;
  int _recordings = 0;

  /// 每次開始錄影時告訴相機的手機方向。
  final startOrientations = <DeviceOrientation>[];

  /// 現在沒關掉的相機。
  Iterable<FakeCameraHandle> get openHandles => handles.where((h) => !h.closed);

  /// 要放行的呼叫。
  Completer<void> hold(String call) => gates[call] = Completer<void>();

  Future<void> run(String call) async {
    calls.add(call);
    if (gates[call] case final gate?) await gate.future;
    if (errors[call] case final e?) throw e;
  }

  @override
  Future<Set<CameraLens>> lenses() async {
    await run('lenses');
    return available;
  }

  @override
  Future<CameraHandle> open(CameraLens lens) async {
    await run('open ${lens.name}');
    final handle = FakeCameraHandle(this, lens);
    handles.add(handle);
    return handle;
  }
}

class FakeCameraHandle implements CameraHandle {
  FakeCameraHandle(this.device, this.lens);

  final FakeCameraDevice device;
  final CameraLens lens;
  bool closed = false;
  double zoom = 1;

  final _errors = StreamController<String>.broadcast();

  @override
  Stream<String> get errors => _errors.stream;

  /// 模擬相機錄到一半自己出錯。
  void emitError(String message) => _errors.add(message);

  @override
  double get minZoom => device.zoomRanges[lens]!.$1;

  @override
  double get maxZoom => device.zoomRanges[lens]!.$2;

  Future<void> _run(String call) {
    if (closed) throw StateError('相機已經關掉了還被叫 $call');
    return device.run(call);
  }

  @override
  Future<void> setZoom(double value) async {
    await _run('zoom $value');
    zoom = value;
  }

  @override
  Future<void> startRecording(DeviceOrientation orientation) {
    device.startOrientations.add(orientation);
    return _run('start');
  }

  @override
  Future<String> stopRecording() async {
    await _run('stop');
    return device.nextPath ?? '/cache/REC${++device._recordings}.mp4';
  }

  @override
  Widget buildPreview() =>
      SizedBox.expand(key: ValueKey('camera:${lens.name}'));

  @override
  Future<void> close() async {
    if (closed) throw StateError('相機被關了兩次');
    closed = true;
    await device.run('close ${lens.name}');
  }
}
