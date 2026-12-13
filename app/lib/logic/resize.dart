/// 拖邊緣改長短：算出新的剪點。
library;

import 'clip.dart';

/// 最短 6 格（0.1 秒，時間軸上看到的時間；跟分割的規則一樣）。
const int minClipFrames = 6;

/// 把 [clip] 的一邊拖到讓它在時間軸上占 [frames] 格，回傳新的剪點。
///
/// [fromStart] 是拖開頭那邊（結尾不動）；否則拖結尾那邊（開頭不動）。
/// 影片類不能超出原片頭尾（[videoLength] 是原片格數），剪掉的部分可以拉回來；
/// 靜止段（照片、黑白、定格）沒有上限，開頭固定 0。
/// 變速的段照時間軸上的長度算：2 倍的段多拉 1 秒，原片多用 2 秒。
/// 存檔本來就不合理（超出原片、比最短還短）時：超出丟 [ClipException]，
/// 比最短還短的可以拉長、不能再縮。
Clip resizeClip(
  Clip clip, {
  required bool fromStart,
  required int frames,
  required int videoLength,
}) {
  if (clip.isStill) {
    final wanted = frames < minClipFrames ? minClipFrames : frames;
    return clip.copyWith(start: 0, end: wanted);
  }
  validateClip(clip, videoLength: videoLength);

  final current = clip.end - clip.start;
  var floor = _shortestSource(clip.speed);
  if (current < floor) floor = current;

  final wanted = sourceOffset(clip, frames < 0 ? 0 : frames);
  if (fromStart) {
    final length = wanted.clamp(floor, clip.end);
    return clip.copyWith(start: clip.end - length);
  }
  final length = wanted.clamp(floor, videoLength - clip.start);
  return clip.copyWith(end: clip.start + length);
}

/// 時間軸上至少 [minClipFrames] 格所需的最少原片格數。
int _shortestSource(int speed) {
  var source = 1;
  while (clipFrames(Clip(file: 'x', start: 0, end: source, speed: speed)) <
      minClipFrames) {
    source++;
  }
  return source;
}
