/// 錄好的檔案要不要放進時間軸。
library;

import 'clip.dart';

/// 少於這麼多格（1 格 = 1/60 秒）就當成誤觸，丟掉。
const int minRecordedFrames = 10;

/// [lengthInFrames] 用檔案實際長度算（不是手指按住多久）。
/// 夠長回傳整支當一段；太短回傳 `null`（呼叫的人要刪檔並提示）。
/// 長度是負的或路徑空白代表程式有錯，丟 [ClipException]。
Clip? recordedClip(String file, {required int lengthInFrames}) {
  if (file.trim().isEmpty) {
    throw const ClipException('影片檔案路徑是空的');
  }
  if (lengthInFrames < 0) {
    throw ClipException('影片長度不正確：$lengthInFrames 格');
  }
  if (lengthInFrames < minRecordedFrames) return null;
  return Clip(file: file, start: 0, end: lengthInFrames);
}
