/// 時間軸的全部內容：片段加文字，還有「文字跟著片段走」的規則。
/// 都回傳新的，不改傳進來的。規則見 `specs/product.md`「文字」。
library;

import 'clip.dart';
import 'sequence.dart';
import 'text_item.dart';
import 'timeline.dart' as tl;
import 'timestamp.dart';

/// 時間軸上的 [start, end) 格；結尾那一格不顯示。
typedef FrameSpan = ({int start, int end});

/// 插入後的時間軸，和被插入那段在整條的第幾格開始。
typedef InsertedData = ({TimelineData data, int startFrame});

class TimelineData {
  const TimelineData({
    this.clips = const [],
    this.texts = const [],
    this.timestamp = const TimestampSettings(),
  });

  final List<Clip> clips;
  final List<TextItem> texts;

  /// 時間戳的開關和樣式（整條共用）；跟片段、文字一起存、一起復原。
  final TimestampSettings timestamp;

  /// 只換時間戳設定。
  TimelineData withTimestamp(TimestampSettings settings) =>
      TimelineData(clips: clips, texts: texts, timestamp: settings);

  /// 這一句在時間軸上的範圍。
  FrameSpan spanOf(TextItem text) => _spanIn(Sequence(clips), text);

  // ───────── 文字的操作 ─────────

  /// 紅線 [frame] 那格開始加一句，長 3 秒（超過片尾就截到片尾）。
  /// 沒有片段、文字是空的、離片尾不到 0.1 秒時丟 [TextException]。
  TimelineData addText(
    int frame, {
    required String text,
    TextLook look = const TextLook(),
  }) {
    if (text.isEmpty) throw const TextException('文字是空的，不能加');
    if (clips.isEmpty) throw const TextException('沒有片段，不能加文字');
    final seq = Sequence(clips);
    final at = frame < 0 ? 0 : frame;
    if (seq.totalFrames - at < minTextFrames) {
      throw const TextException('離片尾不到 0.1 秒，不能加文字');
    }
    final end = at + defaultTextFrames < seq.totalFrames
        ? at + defaultTextFrames
        : seq.totalFrames;
    final u = _unitOf(seq, at);
    final item = TextItem(
      text: text,
      clip: u.clip,
      from: u.unit,
      to: u.unit + (end - at) * seq.clips[u.clip].speed,
      track: _freeTrack(seq, texts, at, end),
      look: look,
    );
    return TimelineData(
      clips: clips,
      texts: [...texts, item],
      timestamp: timestamp,
    );
  }

  /// 第 [index] 句整句搬到從 [frame] 開始（長度不變）。
  /// 不能小於 0、超過片尾；撞到同一條軌的別句就停在撞到的位置。
  TimelineData moveText(int index, int frame) {
    _checkText(index);
    final seq = Sequence(clips);
    final item = texts[index];
    final s = _spanIn(seq, item);
    final length = s.end - s.start;
    var start = _clampInt(frame, 0, seq.totalFrames - length);
    for (final other in _sameTrack(seq, index)) {
      if (start > s.start && other.start >= s.end) {
        if (start > other.start - length) start = other.start - length;
      } else if (start < s.start && other.end <= s.start) {
        if (start < other.end) start = other.end;
      }
    }
    final u = _unitOf(seq, start);
    return _replaceText(
      index,
      item.copyWith(
        clip: u.clip,
        from: u.unit,
        to: u.unit + length * seq.clips[u.clip].speed,
      ),
    );
  }

  /// 拖第 [index] 句的一邊到 [frame]：最短 6 格、不能超出 0 和片尾、不能撞到同一條軌的別句。
  TimelineData resizeText(
    int index, {
    required bool fromStart,
    required int frame,
  }) {
    _checkText(index);
    final seq = Sequence(clips);
    final item = texts[index];
    final s = _spanIn(seq, item);
    final others = _sameTrack(seq, index);
    if (!fromStart) {
      var end = _clampInt(frame, s.start + minTextFrames, seq.totalFrames);
      for (final other in others) {
        if (other.start >= s.end && end > other.start) end = other.start;
      }
      final speed = seq.clips[item.clip].speed;
      return _replaceText(
        index,
        item.copyWith(to: item.from + (end - s.start) * speed),
      );
    }
    var start = _clampInt(frame, 0, s.end - minTextFrames);
    for (final other in others) {
      if (other.end <= s.start && start < other.end) start = other.end;
    }
    final u = _unitOf(seq, start);
    if (u.clip == item.clip) {
      return _replaceText(index, item.copyWith(from: u.unit));
    }
    return _replaceText(
      index,
      item.copyWith(
        clip: u.clip,
        from: u.unit,
        to: u.unit + (s.end - start) * seq.clips[u.clip].speed,
      ),
    );
  }

  TimelineData removeText(int index) {
    _checkText(index);
    return TimelineData(
      clips: clips,
      texts: [...texts]..removeAt(index),
      timestamp: timestamp,
    );
  }

  /// 改文字內容和樣式（沒傳的不改）；改成空字串不行，要刪請用 [removeText]。
  TimelineData updateText(int index, {String? text, TextLook? look}) {
    _checkText(index);
    if (text != null && text.isEmpty) {
      throw const TextException('文字是空的；要刪掉這句請用刪除');
    }
    return _replaceText(index, texts[index].copyWith(text: text, look: look));
  }

  // ───────── 片段的操作（文字跟著走）─────────

  /// 加一段到最後面。
  TimelineData append(Clip added) => TimelineData(
    clips: tl.appendClip(clips, added),
    texts: texts,
    timestamp: timestamp,
  );

  /// 刪掉第 [index] 段（[expected] 的用途同 `removeClip`）：開頭在那段的文字一起刪，
  /// 後面的往前移。
  TimelineData removeClip(int index, Clip expected) {
    final after = tl.removeClip(clips, index, expected);
    return _settled(after, timestamp, [
      for (final t in texts)
        if (t.clip != index)
          t.copyWith(clip: t.clip > index ? t.clip - 1 : t.clip),
    ]);
  }

  /// 把第 [from] 段移到第 [to] 個位置，文字跟著它那段搬。
  TimelineData moveClip(int from, int to, Clip expected) {
    final after = tl.moveClip(clips, from, to, expected);
    int where(int i) {
      if (i == from) return to;
      if (from < to && i > from && i <= to) return i - 1;
      if (from > to && i >= to && i < from) return i + 1;
      return i;
    }

    return _settled(after, timestamp, [
      for (final t in texts) t.copyWith(clip: where(t.clip)),
    ]);
  }

  /// 在原片第 [frame] 格把第 [index] 段切成兩段：文字跟開頭所在的那一半。
  TimelineData split(int index, Clip expected, int frame) {
    final after = tl.splitClip(clips, index, expected, frame);
    final cut = frame * 100;
    return _settled(after, timestamp, [
      for (final t in texts)
        if (t.clip > index || (t.clip == index && t.from >= cut))
          t.copyWith(clip: t.clip + 1)
        else
          t,
    ]);
  }

  /// 第 [index] 段換成 [changed]（改剪點、速度、音量、拖邊緣）。
  ///
  /// 文字記的是原片位置，所以改速度時整句跟著伸縮；剪掉的部分文字也切掉
  /// （切完不到 6 格就刪），但把邊緣拖回來，已經切掉的不會長回來。
  /// 跨到下一段的文字，剪這一段的結尾不切它。
  /// 照片、黑白、定格開頭永遠是 0：拖左邊（[fromStart]）時，文字照「對著那段的
  /// 第幾格」往前或往後移。
  TimelineData replaceClip(int index, Clip changed, {bool fromStart = false}) {
    final after = tl.replaceClip(clips, index, changed);
    final old = clips[index];
    final origin = changed.start * 100;
    final end = changed.end * 100;
    final shift = old.isStill && fromStart
        ? ((old.end - old.start) - (changed.end - changed.start)) * 100
        : 0;
    final result = <TextItem>[];
    for (final t in texts) {
      if (t.clip != index) {
        result.add(t);
        continue;
      }
      final wasInside = t.to <= old.end * 100;
      var from = t.from - shift;
      var to = t.to - shift;
      if (from < origin) from = origin;
      if (from >= end) continue;
      if (wasInside && to > end) to = end;
      final length =
          _div(to - origin, changed.speed) - _div(from - origin, changed.speed);
      if (length < minTextFrames) continue;
      result.add(t.copyWith(from: from, to: to));
    }
    return _settled(after, timestamp, result);
  }

  /// 把 [added] 插在整條的第 [frame] 格（播放線），規則見 `insertAtPlayhead`。
  /// 插入點後面的文字往後移，前面的不動。
  InsertedData insertAt(int frame, Clip added) {
    final r = tl.insertAtPlayhead(clips, frame, added);
    return _inserted(r.clips, r.startFrame);
  }

  /// 在第 [index] 段的原片第 [sourceFrame] 格做定格，規則見 `insertFreeze`。
  InsertedData freezeAt(
    int index,
    int sourceFrame, {
    required int frames,
    Clip? expected,
  }) {
    final r = tl.insertFreeze(
      clips,
      index,
      sourceFrame,
      frames: frames,
      expected: expected,
    );
    return _inserted(r.clips, r.startFrame);
  }

  // ───────── 內部 ─────────

  InsertedData _inserted(List<Clip> after, int startFrame) {
    // 沒動到的段還是同一個物件：第一個不同的位置就是插入（或切開）的地方
    var j = 0;
    while (j < clips.length &&
        j < after.length &&
        identical(after[j], clips[j])) {
      j++;
    }
    final List<TextItem> moved;
    if (after.length == clips.length + 2) {
      final cut = after[j].end * 100;
      moved = [
        for (final t in texts)
          if (t.clip > j || (t.clip == j && t.from >= cut))
            t.copyWith(clip: t.clip + 2)
          else
            t,
      ];
    } else {
      moved = [
        for (final t in texts) t.clip >= j ? t.copyWith(clip: t.clip + 1) : t,
      ];
    }
    return (data: _settled(after, timestamp, moved), startFrame: startFrame);
  }

  void _checkText(int index) {
    if (index < 0 || index >= texts.length) {
      throw TextException('沒有第 ${index + 1} 句文字（共 ${texts.length} 句）');
    }
  }

  TimelineData _replaceText(int index, TextItem changed) => TimelineData(
    clips: clips,
    texts: [...texts]..[index] = changed,
    timestamp: timestamp,
  );

  /// 跟第 [index] 句同一條軌的其他句的範圍。
  List<FrameSpan> _sameTrack(Sequence seq, int index) => [
    for (var i = 0; i < texts.length; i++)
      if (i != index && texts[i].track == texts[index].track)
        _spanIn(seq, texts[i]),
  ];
}

/// 兩份時間軸的內容一模一樣（片段、文字、時間戳設定）。
bool sameData(TimelineData a, TimelineData b) {
  if (!tl.sameClips(a.clips, b.clips)) return false;
  if (a.timestamp != b.timestamp) return false;
  if (a.texts.length != b.texts.length) return false;
  for (var i = 0; i < a.texts.length; i++) {
    if (a.texts[i] != b.texts[i]) return false;
  }
  return true;
}

/// 四捨五入的整數除法（0.5 進位；負數也一樣往遠離 0 的方向進）。
int _div(int n, int d) =>
    n >= 0 ? (n * 2 + d) ~/ (d * 2) : -((-n * 2 + d) ~/ (d * 2));

int _clampInt(int value, int low, int high) {
  if (high < low) return low;
  return value < low ? low : (value > high ? high : value);
}

FrameSpan _spanIn(Sequence seq, TextItem t) {
  final clip = seq.clips[t.clip];
  final base = seq.startOf(t.clip);
  final origin = clip.start * 100;
  return (
    start: base + _div(t.from - origin, clip.speed),
    end: base + _div(t.to - origin, clip.speed),
  );
}

/// 整條的第 [frame] 格在哪一段、對應那段的原片位置（1/100 格）。
/// 超過片尾時照最後一段的速度往後延伸。
({int clip, int unit}) _unitOf(Sequence seq, int frame) {
  final i = seq.locate(frame).index;
  final clip = seq.clips[i];
  final at = frame < 0 ? 0 : frame;
  return (clip: i, unit: clip.start * 100 + (at - seq.startOf(i)) * clip.speed);
}

int _freeTrack(Sequence seq, List<TextItem> texts, int start, int end) {
  final spans = [for (final t in texts) (t.track, _spanIn(seq, t))];
  var track = 0;
  while (spans.any(
    (s) => s.$1 == track && s.$2.start < end && start < s.$2.end,
  )) {
    track++;
  }
  return track;
}

/// 片段改完之後收尾：切掉超出片尾的部分（切完不到 6 格或整句在片尾後就刪），
/// 同一條軌上撞在一起的文字換到最上面放得下的軌。
TimelineData _settled(
  List<Clip> clips,
  TimestampSettings timestamp,
  List<TextItem> texts,
) {
  final seq = Sequence(clips);
  final total = seq.totalFrames;
  final kept = <TextItem>[];
  for (final t in texts) {
    final s = _spanIn(seq, t);
    if (s.start >= total) continue;
    if (s.end <= total) {
      kept.add(t);
      continue;
    }
    if (total - s.start < minTextFrames) continue;
    final clip = seq.clips[t.clip];
    kept.add(
      t.copyWith(
        to: clip.start * 100 + (total - seq.startOf(t.clip)) * clip.speed,
      ),
    );
  }
  return TimelineData(
    clips: clips,
    texts: _resolveTracks(seq, kept),
    timestamp: timestamp,
  );
}

List<TextItem> _resolveTracks(Sequence seq, List<TextItem> texts) {
  final spans = [for (final t in texts) _spanIn(seq, t)];
  final order = [for (var i = 0; i < texts.length; i++) i]
    ..sort((a, b) {
      final byTrack = texts[a].track.compareTo(texts[b].track);
      if (byTrack != 0) return byTrack;
      final byStart = spans[a].start.compareTo(spans[b].start);
      return byStart != 0 ? byStart : a.compareTo(b);
    });
  final placed = <int, List<FrameSpan>>{};
  bool fits(int track, FrameSpan s) => !(placed[track] ?? const []).any(
    (o) => s.start < o.end && o.start < s.end,
  );
  final result = [...texts];
  for (final i in order) {
    var track = texts[i].track;
    if (!fits(track, spans[i])) {
      track = 0;
      while (!fits(track, spans[i])) {
        track++;
      }
      result[i] = texts[i].copyWith(track: track);
    }
    (placed[track] ??= []).add(spans[i]);
  }
  return result;
}
