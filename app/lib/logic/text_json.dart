/// 文字的存檔：一份 JSON 陣列，每句一格資料。格式理由見 `docs/decisions.md`「文字」。
library;

import 'dart:convert';

import 'clip.dart';
import 'sequence.dart';
import 'text_item.dart';
import 'timeline_json.dart';

const _fields = {
  'text',
  'clip',
  'from',
  'to',
  'track',
  'x',
  'y',
  'align',
  'color',
  'shadow',
  'shadowX',
  'shadowY',
  'shadowOpacity',
  'size',
  'font',
  'width',
};

final _colorPattern = RegExp(r'^#[0-9A-Fa-f]{6}$');

/// 文字轉成 JSON 文字。跟預設一樣的樣式欄位不寫。
String encodeTexts(List<TextItem> texts) =>
    jsonEncode([for (final t in texts) _encode(t)]);

Map<String, Object> _encode(TextItem t) {
  const d = TextLook();
  final l = t.look;
  return {
    'text': t.text,
    'clip': t.clip,
    'from': t.from,
    'to': t.to,
    if (t.track != 0) 'track': t.track,
    if (l.x != d.x) 'x': l.x,
    if (l.y != d.y) 'y': l.y,
    if (l.align != d.align) 'align': l.align.name,
    if (l.color != d.color)
      'color': '#${l.color.toRadixString(16).padLeft(6, '0').toUpperCase()}',
    if (l.shadow != d.shadow) 'shadow': l.shadow,
    if (l.shadowX != d.shadowX) 'shadowX': l.shadowX,
    if (l.shadowY != d.shadowY) 'shadowY': l.shadowY,
    if (l.shadowOpacity != d.shadowOpacity) 'shadowOpacity': l.shadowOpacity,
    if (l.size != d.size) 'size': l.size,
    if (l.font != d.font) 'font': l.font,
    if (l.width != d.width) 'width': l.width,
  };
}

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
  const d = TextLook();
  final text = _readText(data, n);
  final clip = _int(data, 'clip', n, low: 0);
  final from = _int(data, 'from', n, low: 0);
  final to = _int(data, 'to', n, low: 0);
  if (to <= from) {
    throw TimelineFormatException('第 $n 句的 to 必須大於 from：from $from，to $to');
  }
  return TextItem(
    text: text,
    clip: clip,
    from: from,
    to: to,
    track: _int(data, 'track', n, low: 0, fallback: 0),
    look: TextLook(
      x: _double(data, 'x', n, minTextPosition, maxTextPosition, fallback: d.x),
      y: _double(data, 'y', n, minTextPosition, maxTextPosition, fallback: d.y),
      align: _readAlign(data, n),
      color: _readColor(data, n),
      shadow: _readBool(data, 'shadow', n, d.shadow),
      shadowX: _int(
        data,
        'shadowX',
        n,
        low: -maxShadowOffset,
        high: maxShadowOffset,
        fallback: d.shadowX,
      ),
      shadowY: _int(
        data,
        'shadowY',
        n,
        low: -maxShadowOffset,
        high: maxShadowOffset,
        fallback: d.shadowY,
      ),
      shadowOpacity: _int(
        data,
        'shadowOpacity',
        n,
        low: 0,
        high: 100,
        fallback: d.shadowOpacity,
      ),
      size: _int(
        data,
        'size',
        n,
        low: minTextSize,
        high: maxTextSize,
        fallback: d.size,
      ),
      font: _readFont(data, n),
      width: _double(
        data,
        'width',
        n,
        minTextWidth,
        maxTextWidth,
        fallback: d.width,
      ),
    ),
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

/// 讀整數欄位；沒寫就用 [fallback]，沒有 [fallback] 的是必填。
int _int(
  Map<String, Object?> data,
  String key,
  int n, {
  int? low,
  int? high,
  int? fallback,
}) {
  if (!data.containsKey(key)) {
    if (fallback != null) return fallback;
    throw TimelineFormatException('第 $n 句少了 $key');
  }
  final value = data[key];
  if (value is! int) {
    throw TimelineFormatException('第 $n 句的 $key 應該是整數，讀到的是：$value');
  }
  if ((low != null && value < low) || (high != null && value > high)) {
    final range = high == null ? '至少 $low' : '要在 $low～$high 之間';
    throw TimelineFormatException('第 $n 句的 $key $range，讀到的是：$value');
  }
  return value;
}

double _double(
  Map<String, Object?> data,
  String key,
  int n,
  double low,
  double high, {
  required double fallback,
}) {
  if (!data.containsKey(key)) return fallback;
  final value = data[key];
  if (value is! num) {
    throw TimelineFormatException('第 $n 句的 $key 應該是數字，讀到的是：$value');
  }
  if (value < low || value > high) {
    throw TimelineFormatException('第 $n 句的 $key 要在 $low～$high 之間，讀到的是：$value');
  }
  return value.toDouble();
}

bool _readBool(Map<String, Object?> data, String key, int n, bool fallback) {
  if (!data.containsKey(key)) return fallback;
  final value = data[key];
  if (value is! bool) {
    throw TimelineFormatException('第 $n 句的 $key 應該是 true 或 false，讀到的是：$value');
  }
  return value;
}

TextAlignment _readAlign(Map<String, Object?> data, int n) {
  if (!data.containsKey('align')) return const TextLook().align;
  final value = data['align'];
  for (final a in TextAlignment.values) {
    if (a.name == value) return a;
  }
  throw TimelineFormatException(
    '第 $n 句的 align 不認識：$value（只能是 ${TextAlignment.values.map((a) => a.name).join('、')}）',
  );
}

int _readColor(Map<String, Object?> data, int n) {
  if (!data.containsKey('color')) return const TextLook().color;
  final value = data['color'];
  if (value is! String || !_colorPattern.hasMatch(value)) {
    throw TimelineFormatException(
      '第 $n 句的 color 應該是 #RRGGBB（例：#FFFFFF），讀到的是：$value',
    );
  }
  return int.parse(value.substring(1), radix: 16);
}

String _readFont(Map<String, Object?> data, int n) {
  if (!data.containsKey('font')) return defaultTextFont;
  final value = data['font'];
  if (value is! String || !textFonts.contains(value)) {
    throw TimelineFormatException(
      '第 $n 句的 font 不認識：$value（只能是 ${textFonts.join('、')}）',
    );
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
