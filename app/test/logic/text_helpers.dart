import 'package:app/logic/timeline_data.dart';

/// 每句「文字 開始-結束 t軌」（時間軸格數），排序後比較，不管清單順序。
List<String> spans(TimelineData d) => [
  for (final t in d.texts)
    '${t.text} ${d.spanOf(t).start}-${d.spanOf(t).end} t${t.track}',
]..sort();

/// 依序在紅線 [frame] 加文字。
TimelineData put(TimelineData d, List<(String, int)> adds) {
  var result = d;
  for (final (text, frame) in adds) {
    result = result.addText(frame, text: text);
  }
  return result;
}

/// 文字是 [text] 的那句在清單第幾個。
int indexOf(TimelineData d, String text) {
  final i = d.texts.indexWhere((t) => t.text == text);
  if (i < 0) throw StateError('沒有「$text」這句');
  return i;
}
