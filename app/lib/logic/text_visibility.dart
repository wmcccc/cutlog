/// 預覽上哪些文字在這一格顯示、怎麼疊。
library;

import 'timeline_data.dart';

/// 紅線在 [frame] 時要畫的文字（`data.texts` 的第幾個），照畫的順序：
/// 軌道小的先畫，下面那條軌（軌道大）畫在後面、蓋在上面。
/// 開始那格顯示，結束那格不顯示。
List<int> textsShownAt(TimelineData data, int frame) {
  final shown = <int>[];
  for (var i = 0; i < data.texts.length; i++) {
    final span = data.spanOf(data.texts[i]);
    if (frame >= span.start && frame < span.end) shown.add(i);
  }
  shown.sort((a, b) {
    final byTrack = data.texts[a].track.compareTo(data.texts[b].track);
    return byTrack != 0 ? byTrack : a.compareTo(b);
  });
  return shown;
}

/// 播放中文字要提早的格數：2 格 = 約 33 毫秒。
/// 手機實測（2026-12-19）：字比畫面晚約 2.6 格（Flutter 重畫文字要一個畫面），
/// 提早 2 格後剩約 0.8 格，跟 InShot（約 1 格）相當；提早 3 格會變成偏早。
const textLeadFrames = 2;

/// 預覽用來決定「顯示哪些文字」的那一格：播放中比畫面提早 [textLeadFrames] 格，
/// 但不超過這一段最後一格（[segmentEnd] 是下一段的起點），免得接縫提早出現下一段的字。
int textLeadFrame(
  int shownFrame, {
  required bool playing,
  required int segmentEnd,
}) {
  if (!playing) return shownFrame;
  final lead = shownFrame + textLeadFrames;
  final last = segmentEnd - 1;
  if (lead > last) return last < shownFrame ? shownFrame : last;
  return lead;
}
