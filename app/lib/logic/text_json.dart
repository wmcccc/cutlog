/// 文字的存檔：一份 JSON 陣列，每句一格資料。格式理由見 `docs/decisions.md`「文字」。
library;

import 'dart:convert';

import 'clip.dart';
import 'sequence.dart';
import 'text_item.dart';
import 'text_look_json.dart';
import 'timeline_json.dart';

const _fields = {'text', 'clip', 'from', 'to', 'track', ...lookFields};

/// 文字轉成 JSON 文字。跟預設一樣的樣式欄位不寫。
String encodeTexts(List<TextItem> texts) =>
    jsonEncode([for (final t in texts) _encode(t)]);

Map<String, Object> _encode(TextItem t) => {
  'text': t.text,
  'clip': t.clip,
  'from': t.from,
  'to': t.to,
  if (t.track != 0) 'track': t.track,
  ...encodeLook(t.look),
};

/// JSON 文字轉回文字；只要有一句讀不懂就丟出 [TimelineFormatException]。
/// 這裡只檢查格式；跟片段對不對得上由 [validateTexts] 檢查。
List<TextItem> decodeTexts(String json) {
  final Object? data;
  try {
    data = jsonDecode(json, reviver: duplicateFieldChecker(unit: '句'));
  } on FormatException catch (e) {
    throw TimelineFormatException('文字不是正確的 JSON：$e');
  }
  if (data is! List<Object?>) {
    throw TimelineFormatException('文字應該是陣列，讀到的是：$data');
  }
  return [for (var i = 0; i < data.length; i++) _decode(data[i], i + 1)];
}

TextItem _decode(Object? data, int n) {
  if (data is! Map<String, Object?>) {
    throw TimelineFormatException('第 $n 句不是文字資料：$data');
  }
  final unknown = data.keys.where((key) => !_fields.contains(key));
  if (unknown.isNotEmpty) {
    throw TimelineFormatException('第 $n 句有不認識的欄位：${unknown.join('、')}');
  }
  final f = JsonFields(data, '第 $n 句', TimelineFormatException.new);
  final text = _readText(data, n);
  final clip = f.integer('clip', low: 0);
  final from = f.integer('from', low: 0);
  final to = f.integer('to', low: 0);
  if (to <= from) {
    throw TimelineFormatException('第 $n 句的 to 必須大於 from：from $from，to $to');
  }
  return TextItem(
    text: text,
    clip: clip,
    from: from,
    to: to,
    track: f.integer('track', low: 0, fallback: 0),
    look: f.look(),
  );
}

String _readText(Map<String, Object?> data, int n) {
  if (!data.containsKey('text')) {
    throw TimelineFormatException('第 $n 句少了 text（文字內容）');
  }
  final value = data['text'];
  if (value is! String) {
    throw TimelineFormatException('第 $n 句的 text 應該是文字，讀到的是：$value');
  }
  if (value.isEmpty) {
    throw TimelineFormatException('第 $n 句的 text 是空字串');
  }
  return value;
}

/// 文字跟片段對不對得上；不對就丟 [TimelineFormatException]，寫出第幾句哪裡不對。
/// 檢查：那一段存在、開頭在那段的剪點範圍內、時間軸上至少 6 格、不超過片尾、
/// 同一條軌不重疊。
void validateTexts(List<Clip> clips, List<TextItem> texts) {
  final seq = Sequence(clips);
  final spans = <({int start, int end})>[];
  for (var i = 0; i < texts.length; i++) {
    final n = i + 1;
    final t = texts[i];
    if (t.clip >= clips.length) {
      throw TimelineFormatException(
        '第 $n 句的 clip 是第 ${t.clip + 1} 段，但時間軸只有 ${clips.length} 段',
      );
    }
    final clip = clips[t.clip];
    if (t.from < clip.start * 100 || t.from >= clip.end * 100) {
      throw TimelineFormatException(
        '第 $n 句的 from 不在第 ${t.clip + 1} 段的剪點範圍內：'
        'from ${t.from}，那段是 ${clip.start * 100}～${clip.end * 100}',
      );
    }
    final origin = clip.start * 100;
    final base = seq.startOf(t.clip);
    final start = base + _round(t.from - origin, clip.speed);
    final end = base + _round(t.to - origin, clip.speed);
    if (end - start < minTextFrames) {
      throw TimelineFormatException(
        '第 $n 句在時間軸上只有 ${end - start} 格，至少要 $minTextFrames 格',
      );
    }
    if (end > seq.totalFrames) {
      throw TimelineFormatException(
        '第 $n 句超過片尾：結尾第 $end 格，片尾是第 ${seq.totalFrames} 格',
      );
    }
    for (var j = 0; j < i; j++) {
      final o = spans[j];
      if (texts[j].track == t.track && start < o.end && o.start < end) {
        throw TimelineFormatException(
          '第 $n 句和第 ${j + 1} 句在同一條軌（第 ${t.track + 1} 條）上重疊',
        );
      }
    }
    spans.add((start: start, end: end));
  }
}

int _round(int n, int d) => (n * 2 + d) ~/ (d * 2);
