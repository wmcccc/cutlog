/// 多段時間軸的操作。都回傳新的清單，不改傳進來的。
library;

import 'clip.dart';

/// 加一段到最後面。
List<Clip> appendClip(List<Clip> clips, Clip added) => [...clips, added];

/// 把第 [index] 段（從 0 開始）換成 [changed]（改剪點用）。
/// 沒有那一段，或那一段已經是別支影片時丟 [ClipException]，避免改錯段。
List<Clip> replaceClip(List<Clip> clips, int index, Clip changed) {
  if (index < 0 || index >= clips.length) {
    throw ClipException('時間軸沒有第 ${index + 1} 段（共 ${clips.length} 段）');
  }
  if (clips[index].file != changed.file) {
    throw ClipException(
      '第 ${index + 1} 段已經是別支影片，沒有改\n'
      '原本：${clips[index].file}\n要改成：${changed.file}',
    );
  }
  return [...clips]..[index] = changed;
}
