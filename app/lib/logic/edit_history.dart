/// 復原／重做的紀錄：每次改時間軸（片段和文字）前後的整份內容。
/// 只放記憶體，關掉 app 就沒了。
library;

import 'timeline_data.dart';

class EditHistory {
  final List<TimelineData> _undo = [];
  final List<TimelineData> _redo = [];

  /// 復原要換回的時間軸；沒得復原是 null。
  TimelineData? get undoTarget => _undo.lastOrNull;
  TimelineData? get redoTarget => _redo.lastOrNull;

  /// 紀錄裡出現過的影片：復原可能用到，縮圖和讀取權限要留著。
  Set<String> get files => {
    for (final data in [..._undo, ..._redo])
      for (final clip in data.clips) clip.file,
  };

  /// 時間軸從 [before] 改成 [after] 了。
  void record(TimelineData before, TimelineData after) {
    if (sameData(before, after)) return;
    _undo.add(before);
    _redo.clear();
  }

  /// [undoTarget] 已經存回去了；[current] 是復原前的時間軸。
  void undone(TimelineData current) {
    _undo.removeLast();
    _redo.add(current);
  }

  void redone(TimelineData current) {
    _redo.removeLast();
    _undo.add(current);
  }

  void clear() {
    _undo.clear();
    _redo.clear();
  }
}
