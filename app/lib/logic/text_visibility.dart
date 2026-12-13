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
