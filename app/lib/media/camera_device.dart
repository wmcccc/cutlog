/// 相機硬體的介面。真的相機和電腦測試用的假相機都照這個做；
/// 順序、中斷這些規則放在 `camera_session.dart`，不放在這裡。
library;

import 'package:flutter/widgets.dart';

/// 後鏡頭或前鏡頭。
enum CameraLens { back, front }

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

  Future<void> setZoom(double zoom);
  Future<void> startRecording();

  /// 停止錄影，回傳錄好的檔案路徑。
  Future<String> stopRecording();

  /// 相機即時畫面。
  Widget buildPreview();

  Future<void> close();
}
