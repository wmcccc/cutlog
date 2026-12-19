/// 文字樣式（[TextLook]）的存檔欄位：文字存檔和模板存檔共用同一套寫法和檢查，
/// 兩邊只差錯誤訊息的開頭（「第 3 句」／「第 2 個模板」）。
library;

import 'text_item.dart';

/// 樣式的欄位名稱。
const lookFields = {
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

/// 樣式轉成 JSON 欄位；跟 [base]（預設樣式）一樣的不寫。
/// 時間戳的預設樣式跟文字不同，讀的時候要用同一個 [base]。
Map<String, Object> encodeLook(TextLook l, {TextLook base = const TextLook()}) {
  final d = base;
  return {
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

/// 讀一格 JSON 資料的欄位；讀不懂就用 [fail] 做出錯誤丟出去，
/// 訊息開頭是 [who]（例：「第 3 句」）。
class JsonFields {
  JsonFields(this.data, this.who, this.fail);

  final Map<String, Object?> data;
  final String who;
  final Exception Function(String message) fail;

  bool has(String key) => data.containsKey(key);

  Never error(String message) => throw fail(message);

  /// 整數欄位；沒寫就用 [fallback]，沒有 [fallback] 的是必填。
  int integer(String key, {int? low, int? high, int? fallback}) {
    if (!has(key)) {
      if (fallback != null) return fallback;
      error('$who少了 $key');
    }
    final value = data[key];
    if (value is! int) error('$who的 $key 應該是整數，讀到的是：$value');
    if ((low != null && value < low) || (high != null && value > high)) {
      final range = high == null ? '至少 $low' : '要在 $low～$high 之間';
      error('$who的 $key $range，讀到的是：$value');
    }
    return value;
  }

  double number(
    String key,
    double low,
    double high, {
    required double fallback,
  }) {
    if (!has(key)) return fallback;
    final value = data[key];
    if (value is! num) error('$who的 $key 應該是數字，讀到的是：$value');
    if (value < low || value > high) {
      error('$who的 $key 要在 $low～$high 之間，讀到的是：$value');
    }
    return value.toDouble();
  }

  bool flag(String key, bool fallback) {
    if (!has(key)) return fallback;
    final value = data[key];
    if (value is! bool) error('$who的 $key 應該是 true 或 false，讀到的是：$value');
    return value;
  }

  /// 樣式欄位（[lookFields]）；沒寫的用 [base] 的值。
  TextLook look({TextLook base = const TextLook()}) {
    final d = base;
    return TextLook(
      x: number('x', minTextPosition, maxTextPosition, fallback: d.x),
      y: number('y', minTextPosition, maxTextPosition, fallback: d.y),
      align: _align(d.align),
      color: _color(d.color),
      shadow: flag('shadow', d.shadow),
      shadowX: integer(
        'shadowX',
        low: -maxShadowOffset,
        high: maxShadowOffset,
        fallback: d.shadowX,
      ),
      shadowY: integer(
        'shadowY',
        low: -maxShadowOffset,
        high: maxShadowOffset,
        fallback: d.shadowY,
      ),
      shadowOpacity: integer(
        'shadowOpacity',
        low: 0,
        high: 100,
        fallback: d.shadowOpacity,
      ),
      size: integer(
        'size',
        low: minTextSize,
        high: maxTextSize,
        fallback: d.size,
      ),
      font: _font(d.font),
      width: number('width', minTextWidth, maxTextWidth, fallback: d.width),
    );
  }

  TextAlignment _align(TextAlignment fallback) {
    if (!has('align')) return fallback;
    final value = data['align'];
    for (final a in TextAlignment.values) {
      if (a.name == value) return a;
    }
    error(
      '$who的 align 不認識：$value（只能是 ${TextAlignment.values.map((a) => a.name).join('、')}）',
    );
  }

  int _color(int fallback) {
    if (!has('color')) return fallback;
    final value = data['color'];
    if (value is! String || !_colorPattern.hasMatch(value)) {
      error('$who的 color 應該是 #RRGGBB（例：#FFFFFF），讀到的是：$value');
    }
    return int.parse(value.substring(1), radix: 16);
  }

  String _font(String fallback) {
    if (!has('font')) return fallback;
    final value = data['font'];
    if (value is! String || !isFontId(value)) {
      error('$who的 font 不認識：$value（只能是 $defaultTextFont 或 u_ 加小寫 16 進位的匯入字型）');
    }
    return value;
  }
}
