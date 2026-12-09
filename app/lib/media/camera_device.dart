/// 相機硬體的介面。真的相機和電腦測試用的假相機都照這個做；
/// 順序、中斷這些規則放在 `camera_session.dart`，不放在這裡。
library;

import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:flutter/widgets.dart';

/// 後鏡頭或前鏡頭。
enum CameraLens { back, front }

/// 錄影需要的兩個權限。
enum CameraPermission { camera, microphone }

/// 打不開相機是因為沒有權限。套件一次只回報第一個缺的（相機優先）。
/// 使用者選過「不再詢問」時系統不會再跳對話框、直接回報拒絕，這裡分辨不出來。
class CameraPermissionException implements Exception {
  const CameraPermissionException(this.missing, this.message);

  final CameraPermission missing;

  /// 套件原本的錯誤訊息。
  final String message;

  @override
  String toString() => message;
}

abstract class CameraDevice {
  /// 手機上有哪些鏡頭。
  Future<Set<CameraLens>> lenses();

  /// 打開一個鏡頭；失敗（含沒權限）就丟例外，訊息要完整。
  Future<CameraHandle> open(CameraLens lens);
}

/// 一個已經打開的鏡頭。
abstract class CameraHandle {
  double get minZoom;
  double get maxZoom;

  /// 相機自己出錯（例：被別的 app 搶走、鏡頭斷線）時，送出完整的錯誤描述。
  /// 自己叫 [close] 之後不會再送。
  Stream<String> get errors;

  Future<void> setZoom(double zoom);

  /// 開始錄影。[orientation] 是按下時手機實際怎麼拿，影片照這個方向標旋轉資訊，
  /// 錄到一半轉手機也不會變（拍攝頁固定直向，相機自己看不出手機怎麼拿）。
  Future<void> startRecording(DeviceOrientation orientation);

  /// 停止錄影，回傳錄好的檔案路徑。
  Future<String> stopRecording();

  /// 相機即時畫面。
  Widget buildPreview();

  Future<void> close();
}
