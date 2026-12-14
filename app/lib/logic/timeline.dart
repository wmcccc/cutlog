/// 多段時間軸的操作。都回傳新的清單，不改傳進來的。
library;

import 'clip.dart';
import 'sequence.dart';

/// 加一段到最後面。
List<Clip> appendClip(List<Clip> clips, Clip added) => [...clips, added];

/// 分割後每一半至少幾格（0.1 秒）。
const int minSplitFrames = 6;

/// 在影片的第 [frame] 格切開，兩半是不是都夠長。
/// 「至少 0.1 秒」算時間軸上看到的長度（變速後）。
bool canSplitAt(Clip clip, int frame) =>
    frame > clip.start &&
    frame < clip.end &&
    clipFrames(clip.copyWith(end: frame)) >= minSplitFrames &&
    clipFrames(clip.copyWith(start: frame)) >= minSplitFrames;

/// 兩份時間軸的內容一模一樣。
bool sameClips(List<Clip> a, List<Clip> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].file != b[i].file ||
        a[i].start != b[i].start ||
        a[i].end != b[i].end ||
        a[i].speed != b[i].speed ||
        a[i].volume != b[i].volume ||
        a[i].type != b[i].type ||
        a[i].freezeAt != b[i].freezeAt) {
      return false;
    }
  }
  return true;
}

/// 把第 [index] 段在影片的第 [frame] 格切成兩段。
/// [expected] 是畫面上看到的那一段；對不上就丟 [ClipException]，避免切錯段。
List<Clip> splitClip(List<Clip> clips, int index, Clip expected, int frame) {
  _checkShown(clips, index, expected);
  if (!canSplitAt(expected, frame)) {
    throw const ClipException('離剪點頭尾不到 0.1 秒，不能分割');
  }
  return [...clips]..replaceRange(index, index + 1, [
    expected.copyWith(end: frame),
    expected.copyWith(start: frame),
  ]);
}

/// 刪掉第 [index] 段；[expected] 的用途同 [splitClip]。
List<Clip> removeClip(List<Clip> clips, int index, Clip expected) {
  _checkShown(clips, index, expected);
  return [...clips]..removeAt(index);
}

void _checkShown(List<Clip> clips, int index, Clip expected) {
  if (index < 0 || index >= clips.length) {
    throw ClipException('時間軸沒有第 ${index + 1} 段（共 ${clips.length} 段）');
  }
  if (!sameClips([clips[index]], [expected])) {
    throw ClipException('第 ${index + 1} 段跟畫面上的不一樣，沒有改');
  }
}

/// 把第 [from] 段移到第 [to] 個位置（移完後的位置，從 0 開始）。
/// [expected] 是畫面上拖的那一段；對不上就丟 [ClipException]，避免移錯段。
List<Clip> moveClip(List<Clip> clips, int from, int to, Clip expected) {
  _checkShown(clips, from, expected);
  if (to < 0 || to >= clips.length) {
    throw ClipException('不能移到第 ${to + 1} 個位置（共 ${clips.length} 段）');
  }
  final moved = [...clips]..removeAt(from);
  return moved..insert(to, expected);
}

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

/// 插入後的時間軸，和被插入那段在整條的第幾格開始。
typedef Inserted = ({List<Clip> clips, int startFrame});

/// 把 [added] 插在整條的第 [frame] 格（播放線）。
/// 在段中間就切開；離段頭尾不到 [minSplitFrames] 格、或太短切不了就插在交界；
/// 空時間軸或播放線在最後就加在最後。
Inserted insertAtPlayhead(List<Clip> clips, int frame, Clip added) {
  final seq = Sequence(clips);
  if (clips.isEmpty || frame >= seq.totalFrames) {
    return _inserted([...clips, added], clips.length);
  }
  final at = frame < 0 ? 0 : frame;
  final located = seq.locate(at);
  final i = located.index;
  final clip = clips[i];
  if (canSplitAt(clip, located.sourceFrame)) {
    return _inserted(
      [...clips]..replaceRange(i, i + 1, [
        clip.copyWith(end: located.sourceFrame),
        added,
        clip.copyWith(start: located.sourceFrame),
      ]),
      i + 1,
    );
  }
  final intoClip = at - seq.startOf(i);
  final before = intoClip * 2 < clipFrames(clip);
  final pos = before ? i : i + 1;
  return _inserted([...clips]..insert(pos, added), pos);
}

/// 在第 [index] 段的原片第 [sourceFrame] 格做定格，長 [frames] 格。
/// [expected] 是畫面上看到的那一段，對不上就丟 [ClipException]。
/// 前後兩半保留；太靠近頭尾切不了時，定格放在那一端，停的還是那一格。
Inserted insertFreeze(
  List<Clip> clips,
  int index,
  int sourceFrame, {
  required int frames,
  Clip? expected,
}) {
  if (index < 0 || index >= clips.length) {
    throw ClipException('時間軸沒有第 ${index + 1} 段（共 ${clips.length} 段）');
  }
  // 畫面上看到的那段要還是同一段，不然會做在別段上
  if (expected != null) _checkShown(clips, index, expected);
  final clip = clips[index];
  if (clip.isStill) {
    throw const ClipException('照片、黑白、定格不能再做定格');
  }
  if (sourceFrame < clip.start || sourceFrame >= clip.end) {
    throw ClipException('定格的那格不在這一段裡：第 $sourceFrame 格');
  }
  final freeze = Clip.freeze(clip.file, at: sourceFrame, frames: frames);
  if (canSplitAt(clip, sourceFrame)) {
    return _inserted(
      [...clips]..replaceRange(index, index + 1, [
        clip.copyWith(end: sourceFrame),
        freeze,
        clip.copyWith(start: sourceFrame),
      ]),
      index + 1,
    );
  }
  final before = (sourceFrame - clip.start) * 2 < clip.end - clip.start;
  final pos = before ? index : index + 1;
  return _inserted([...clips]..insert(pos, freeze), pos);
}

Inserted _inserted(List<Clip> list, int index) =>
    (clips: list, startFrame: Sequence(list).startOf(index));
