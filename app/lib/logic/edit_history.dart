/// 復原／重做的紀錄：每次改時間軸前後的整份清單。
/// 只放記憶體，關掉 app 就沒了。
library;

import 'clip.dart';
import 'timeline.dart';

class EditHistory {
  final List<List<Clip>> _undo = [];
  final List<List<Clip>> _redo = [];

  /// 復原要換回的時間軸；沒得復原是 null。
  List<Clip>? get undoTarget => _undo.lastOrNull;
  List<Clip>? get redoTarget => _redo.lastOrNull;

  /// 紀錄裡出現過的影片：復原可能用到，縮圖和讀取權限要留著。
  Set<String> get files => {
    for (final clips in [..._undo, ..._redo])
      for (final clip in clips) clip.file,
  };

  /// 時間軸從 [before] 改成 [after] 了。
  void record(List<Clip> before, List<Clip> after) {
    if (sameClips(before, after)) return;
    _undo.add(before);
    _redo.clear();
  }

  /// [undoTarget] 已經存回去了；[current] 是復原前的時間軸。
  void undone(List<Clip> current) {
    _undo.removeLast();
    _redo.add(current);
  }

  void redone(List<Clip> current) {
    _redo.removeLast();
    _undo.add(current);
  }

  void clear() {
    _undo.clear();
    _redo.clear();
  }
}
