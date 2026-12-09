/// 管理「現在開著哪個鏡頭、有沒有在錄」，並守住順序規則：
///
/// - 開、關、開始、停止、切換一次只做一件，照叫的順序排隊。
/// - 錄影中被要求關掉（來電、切到背景）：等停止、拿到檔案後才真的關。
/// - 任何一步出錯就把相機關掉，下次 [CameraSession.open] 重新開一個乾淨的。
library;

import 'dart:async';

import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:flutter/widgets.dart';

import 'camera_device.dart';

/// 呼叫的順序不對，或相機回報的東西不能用。
class CameraSessionException implements Exception {
  const CameraSessionException(this.message);
  final String message;

  @override
  String toString() => message;
}

class CameraSession {
  CameraSession(this._device);

  final CameraDevice _device;

  CameraHandle? _handle;
  CameraLens _lens = CameraLens.back;
  Set<CameraLens> _lenses = const {};
  bool _recording = false;
  bool _closeAfterStop = false;

  final _errors = StreamController<String>.broadcast();
  StreamSubscription<String>? _errorSubscription;

  /// 相機自己出錯（不是我們叫它做的事失敗）。送出時相機已經關掉了，
  /// 錄到一半的檔案拿不到；再 [open] 就是乾淨的新相機。
  Stream<String> get errors => _errors.stream;

  /// 排隊中的最後一件事。
  Future<void> _last = Future<void>.value();

  bool get isOpen => _handle != null;
  bool get isRecording => _recording;

  /// 現在（或下次打開時）用的鏡頭。
  CameraLens get lens => _lens;
  bool get canSwitchLens => _lenses.length > 1;

  double get minZoom => _opened.minZoom;
  double get maxZoom => _opened.maxZoom;

  CameraHandle get _opened =>
      _handle ?? (throw const CameraSessionException('相機還沒打開'));

  Future<T> _inOrder<T>(Future<T> Function() action) {
    final result = _last.then((_) => action());
    // 錯誤交給呼叫的人；排隊的下一件事照常做
    _last = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// 打開相機；已經開著就不做事。收檔前叫的話，取消原本要做的關閉。
  Future<void> open() => _inOrder(() async {
    _closeAfterStop = false;
    if (_handle != null) return;
    _lenses = await _device.lenses();
    if (_lenses.isEmpty) {
      throw const CameraSessionException('這支手機找不到任何相機');
    }
    final lens = _lenses.contains(_lens) ? _lens : _lenses.first;
    _handle = await _device.open(lens);
    _lens = lens;
    _watch(_handle!);
  });

  /// 關掉相機。錄影中的話，等 [stopRecording] 拿到檔案後才關。
  Future<void> close() => _inOrder(() async {
    if (_recording) {
      _closeAfterStop = true;
      return;
    }
    await _release();
  });

  /// [orientation]：按下時手機實際怎麼拿（見 [CameraHandle.startRecording]）。
  Future<void> startRecording(DeviceOrientation orientation) =>
      _inOrder(() async {
        final handle = _opened;
        if (_recording) throw const CameraSessionException('已經在錄影了');
        // 還在做的回 1 倍可能被開始錄影取消（CameraX 重建工作階段）：做完也不算數。
        // 已經確定在 1 倍的不受影響。
        _zoomOrRecordCalls++;
        try {
          await handle.startRecording(orientation);
        } catch (_) {
          await _releaseAfterFailure();
          rethrow;
        }
        _recording = true;
      });

  /// 停止錄影，回傳錄好的檔案路徑。
  Future<String> stopRecording() => _inOrder(() async {
    if (!_recording) throw const CameraSessionException('沒有在錄影');
    final String path;
    try {
      path = await _opened.stopRecording();
      if (path.trim().isEmpty) {
        throw const CameraSessionException('停止錄影後沒有拿到檔案路徑');
      }
    } catch (_) {
      await _releaseAfterFailure();
      rethrow;
    }
    _recording = false;
    // 檔案已經到手，關相機失敗不能讓它弄丟
    if (_closeAfterStop) await _releaseAfterFailure();
    return path;
  });

  /// 換另一個鏡頭。新的打不開時，[lens] 維持原本的，重開會回到它。
  Future<void> switchLens() => _inOrder(() async {
    _opened;
    if (_recording) throw const CameraSessionException('錄影中不能切換鏡頭');
    if (!canSwitchLens) {
      throw const CameraSessionException('這支手機只有一個鏡頭');
    }
    final next = _lens == CameraLens.back ? CameraLens.front : CameraLens.back;
    await _release();
    _handle = await _device.open(next);
    _lens = next;
    _watch(_handle!);
  });

  /// 變焦不跟其他動作排隊：手指滑得快時，不能讓停止錄影等一長串變焦做完。
  /// 也不等前一個變焦做完：相機每次要約 0.2～0.3 秒才回覆（手機實測），
  /// 等它就跟不上手指。新的會取代舊的，套件把「舊的被取消」當成功回傳。
  /// 相機沒開就不做事（手指還在滑、相機剛好被收走）。
  Future<void> setZoom(double zoom) async {
    _atResetZoom = null;
    _zoomOrRecordCalls++;
    await _handle?.setZoom(zoom);
  }

  /// 回到 1 倍（相機不支援 1 倍時取最接近的）。
  /// 是最後送出的變焦，所以會取代還在做的，不會被它蓋回去。
  ///
  /// 已經確定在 1 倍就不送：相機每次要約 0.3 秒才回覆（手機實測），
  /// 沒變焦的錄影放開後不用白等。
  Future<void> resetZoom() async {
    final handle = _handle;
    if (handle == null) return;
    if (identical(_atResetZoom, handle)) return;
    final call = ++_zoomOrRecordCalls;
    await handle.setZoom(1.0.clamp(handle.minZoom, handle.maxZoom));
    // 做完之前又變焦或開始錄影：相機可能取消了這次（套件照樣回報成功），不確定
    if (call == _zoomOrRecordCalls && identical(_handle, handle)) {
      _atResetZoom = handle;
    }
  }

  /// 確定停在 1 倍的相機：上一個送給它的變焦就是回 1 倍、做完了，
  /// 之後沒再變焦、沒開始錄影。換鏡頭、重開都是新的相機，自然不算。
  CameraHandle? _atResetZoom;

  /// [setZoom]、[resetZoom]、[startRecording] 叫了幾次，用來看回 1 倍做完前有沒有別的事插進來。
  int _zoomOrRecordCalls = 0;

  /// 相機即時畫面。
  Widget buildPreview() => _opened.buildPreview();

  void _watch(CameraHandle handle) {
    _errorSubscription = handle.errors.listen((message) {
      // 已經換掉或關掉的相機，晚到的錯誤不理
      if (!identical(_handle, handle)) return;
      unawaited(_failWith(message));
    });
  }

  /// 相機自己出錯：先關掉，再通知（通知時 [isOpen] 已經是 false）。
  Future<void> _failWith(String message) async {
    await _releaseAfterFailure();
    _errors.add(message);
  }

  Future<void> _release() async {
    unawaited(_errorSubscription?.cancel());
    _errorSubscription = null;
    final handle = _handle;
    _handle = null;
    _recording = false;
    _closeAfterStop = false;
    await handle?.close();
  }

  /// 已經有更重要的結果（原本的錯誤或錄好的檔案）要交出去時用：
  /// 關相機的錯誤只記錄，不蓋掉它。
  Future<void> _releaseAfterFailure() async {
    try {
      await _release();
    } catch (error, stack) {
      debugPrint('關相機失敗：$error\n$stack');
    }
  }
}
