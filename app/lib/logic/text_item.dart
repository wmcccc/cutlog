/// 一句文字和它的樣式。時間怎麼記、怎麼跟著片段走見 `timeline_data.dart`。
library;

/// 文字不合理（沒有片段、文字是空的、沒有那一句）。
class TextException implements Exception {
  const TextException(this.message);

  final String message;

  @override
  String toString() => message;
}

enum TextAlignment { left, center, right }

/// 第一版只有思源黑體一套（`docs/decisions.md`「文字」）。
const List<String> textFonts = ['notoSansTC'];
const String defaultTextFont = 'notoSansTC';

final _importedFontId = RegExp(r'^u_[0-9a-f]+$');

/// 匯入字型的 id 寫法：`u_` 加小寫 16 進位（檔案內容的雜湊，見 `text_font.dart`）。
bool isImportedFontId(String id) => _importedFontId.hasMatch(id);

/// `font` 欄位合法的寫法：內建的思源黑體，或匯入字型的 id。
/// 只看寫法，不看清單裡有沒有（字型不見只標「!」，不能讓整份時間軸讀不進來）。
bool isFontId(String id) => id == defaultTextFont || isImportedFontId(id);

/// 大小以參考寬度 600 的畫面為準（匯出時整體放大，見 `docs/archive/04-text.md` R3）。
const int minTextSize = 8;
const int maxTextSize = 300;
const int defaultTextSize = 56;

/// 文字框寬度，畫面寬的幾倍。
const double minTextWidth = 0.1;
const double maxTextWidth = 1;
const double defaultTextWidth = 0.8;

/// 文字框中心的位置，畫面寬高的幾倍：0～1 在畫面內，最多拖出畫面一個畫面寬高。
const double minTextPosition = -1;
const double maxTextPosition = 2;

/// 陰影位移（參考寬度的像素）和透明度（百分比）。
const int maxShadowOffset = 30;
const int defaultShadowOffset = 2;
const int defaultShadowOpacity = 60;

/// 文字最短 6 格（0.1 秒），新增預設 180 格（3 秒）。
const int minTextFrames = 6;
const int defaultTextFrames = 180;

/// 文字的樣式。
class TextLook {
  const TextLook({
    this.x = 0.5,
    this.y = 0.5,
    this.align = TextAlignment.center,
    this.color = 0xFFFFFF,
    this.shadow = true,
    this.shadowX = defaultShadowOffset,
    this.shadowY = defaultShadowOffset,
    this.shadowOpacity = defaultShadowOpacity,
    this.size = defaultTextSize,
    this.font = defaultTextFont,
    this.width = defaultTextWidth,
  });

  /// 文字框中心，畫面寬、高的比例。
  final double x;
  final double y;
  final TextAlignment align;

  /// 0xRRGGBB。
  final int color;
  final bool shadow;
  final int shadowX;
  final int shadowY;

  /// 百分比，0～100。
  final int shadowOpacity;
  final int size;
  final String font;

  /// 文字框寬度，畫面寬的比例。
  final double width;

  TextLook copyWith({
    double? x,
    double? y,
    TextAlignment? align,
    int? color,
    bool? shadow,
    int? shadowX,
    int? shadowY,
    int? shadowOpacity,
    int? size,
    String? font,
    double? width,
  }) => TextLook(
    x: x ?? this.x,
    y: y ?? this.y,
    align: align ?? this.align,
    color: color ?? this.color,
    shadow: shadow ?? this.shadow,
    shadowX: shadowX ?? this.shadowX,
    shadowY: shadowY ?? this.shadowY,
    shadowOpacity: shadowOpacity ?? this.shadowOpacity,
    size: size ?? this.size,
    font: font ?? this.font,
    width: width ?? this.width,
  );

  @override
  bool operator ==(Object other) =>
      other is TextLook &&
      x == other.x &&
      y == other.y &&
      align == other.align &&
      color == other.color &&
      shadow == other.shadow &&
      shadowX == other.shadowX &&
      shadowY == other.shadowY &&
      shadowOpacity == other.shadowOpacity &&
      size == other.size &&
      font == other.font &&
      width == other.width;

  @override
  int get hashCode => Object.hash(
    x,
    y,
    align,
    color,
    shadow,
    shadowX,
    shadowY,
    shadowOpacity,
    size,
    font,
    width,
  );
}

/// 時間軸上的一句文字。
///
/// 位置記成「開頭在第 [clip] 段（從 0 起）的原片位置」，單位 1/100 格：
/// [from]、[to] 都是那一段的原片位置 ×100。時間軸上的格數由 `TimelineData.spanOf`
/// 用那一段的速度算出來，所以改速度再改回來，文字完全回到原位。
/// 跨到下一段的文字，[to] 照這一段的速度往後延伸（可以超過這段的結尾）。
class TextItem {
  const TextItem({
    required this.text,
    required this.clip,
    required this.from,
    required this.to,
    this.track = 0,
    this.look = const TextLook(),
  });

  final String text;
  final int clip;
  final int from;
  final int to;

  /// 第幾條文字軌（從 0 起）；同一條軌上的文字不重疊。
  final int track;
  final TextLook look;

  TextItem copyWith({
    String? text,
    int? clip,
    int? from,
    int? to,
    int? track,
    TextLook? look,
  }) => TextItem(
    text: text ?? this.text,
    clip: clip ?? this.clip,
    from: from ?? this.from,
    to: to ?? this.to,
    track: track ?? this.track,
    look: look ?? this.look,
  );

  @override
  bool operator ==(Object other) =>
      other is TextItem &&
      text == other.text &&
      clip == other.clip &&
      from == other.from &&
      to == other.to &&
      track == other.track &&
      look == other.look;

  @override
  int get hashCode => Object.hash(text, clip, from, to, track, look);
}

/// 把樣式拉回合理範圍：位置 -1～2、大小 8～300、框寬 0.1～1、
/// 陰影位移 ±30、陰影透明度 0～100。拖過頭就停在邊界（`specs/product.md`「文字」）。
TextLook clampLook(TextLook look) => look.copyWith(
  x: look.x.clamp(minTextPosition, maxTextPosition).toDouble(),
  y: look.y.clamp(minTextPosition, maxTextPosition).toDouble(),
  size: look.size.clamp(minTextSize, maxTextSize),
  width: look.width.clamp(minTextWidth, maxTextWidth).toDouble(),
  shadowX: look.shadowX.clamp(-maxShadowOffset, maxShadowOffset),
  shadowY: look.shadowY.clamp(-maxShadowOffset, maxShadowOffset),
  shadowOpacity: look.shadowOpacity.clamp(0, 100),
);
