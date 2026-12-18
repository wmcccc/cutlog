/// 文字的排版和畫法。預覽和匯出用同一套（`specs/04-text.md` R3）：
/// 一律用參考寬度 [textReferenceWidth] 排版一次，再整體放大縮小，
/// 不在不同大小各自排版（各自排版時字寬進位不同，換行可能落在不同字）。
library;

import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../logic/text_item.dart';

/// 排版用的參考畫面寬度；`TextLook.size` 和陰影位移都以它為準。
const double textReferenceWidth = 600;

/// 圖片四周留給陰影的空間（參考寬度的像素），陰影位移最多 ±30。
final double textPad = maxShadowOffset.toDouble();

/// 排版結果（單位：參考寬度的像素）。
class TextLayout {
  const TextLayout({
    required this.lines,
    required this.width,
    required this.height,
  });

  /// 排出幾行（含自己按的換行和自動換行）。
  final int lines;

  /// 文字框寬度（`TextLook.width` × 參考寬度）。
  final double width;

  /// 排出來的高度。
  final double height;
}

TextPainter _painter(String text, TextLook look, String? family, Color color) {
  final boxWidth = look.width * textReferenceWidth;
  return TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontFamily: family,
        fontSize: look.size.toDouble(),
        color: color,
        height: 1.25,
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: switch (look.align) {
      TextAlignment.left => TextAlign.left,
      TextAlignment.center => TextAlign.center,
      TextAlignment.right => TextAlign.right,
    },
  )..layout(minWidth: boxWidth, maxWidth: boxWidth);
}

void _checkFont(TextLook look) {
  if (!textFonts.contains(look.font)) {
    throw TextException('不認得的字型「${look.font}」，目前只有：${textFonts.join('、')}');
  }
}

/// 把 [text] 用 [look] 排版（參考寬度）。字型不認得時丟 [TextException]。
TextLayout layoutText(String text, TextLook look) {
  _checkFont(look);
  return _layout(text, look, look.font);
}

TextLayout _layout(String text, TextLook look, String? family) {
  final p = _painter(text, look, family, const Color(0xFFFFFFFF));
  final result = TextLayout(
    lines: p.computeLineMetrics().length,
    width: look.width * textReferenceWidth,
    height: p.height,
  );
  p.dispose();
  return result;
}

/// 文字框在 [frame] 大小的畫面上的位置（不含陰影的留邊）。
/// 中心在（x×寬、y×高），可以在畫面外。
Rect textBoxRect(TextLayout layout, TextLook look, Size frame) {
  final scale = frame.width / textReferenceWidth;
  return Rect.fromCenter(
    center: Offset(look.x * frame.width, look.y * frame.height),
    width: layout.width * scale,
    height: layout.height * scale,
  );
}

/// 匯出：文字圖片（[renderTextImage] 畫出來的那張）放在 [frame] 大小的匯出畫面的
/// 哪裡，單位是像素。位置和預覽同一個文字框（[textBoxRect]），只是往外多留陰影的
/// 邊；大小和 [renderTextImage] 用 `scale = frame.width / 600` 畫出來的一樣。
/// 可以是負數（一部分在畫面外）。
({int x, int y, int width, int height}) textImageRect(
  TextLayout layout,
  TextLook look,
  Size frame,
) {
  final scale = frame.width / textReferenceWidth;
  final box = textBoxRect(layout, look, frame);
  return (
    x: (box.left - textPad * scale).round(),
    y: (box.top - textPad * scale).round(),
    width: ((layout.width + 2 * textPad) * scale).ceil(),
    height: ((layout.height + 2 * textPad) * scale).ceil(),
  );
}

/// 畫一句文字：左上角在 [canvas] 的原點（含陰影留邊 [textPad]），放大 [scale] 倍。
/// 預覽和匯出的圖都用這個。[family] 是 null 時用預設字型（測試用）。
void paintText(
  ui.Canvas canvas,
  String text,
  TextLook look, {
  double scale = 1,
  String? family = 'notoSansTC',
}) {
  _checkFont(look);
  canvas.save();
  canvas.scale(scale);
  canvas.translate(textPad, textPad);
  if (look.shadow && look.shadowOpacity > 0) {
    final shadow = _painter(
      text,
      look,
      family,
      Color.fromRGBO(0, 0, 0, look.shadowOpacity / 100),
    );
    shadow.paint(
      canvas,
      Offset(look.shadowX.toDouble(), look.shadowY.toDouble()),
    );
    shadow.dispose();
  }
  final main = _painter(text, look, family, Color(0xFF000000 | look.color));
  main.paint(canvas, Offset.zero);
  main.dispose();
  canvas.restore();
}

/// 預覽：把文字畫到 [frame] 大小的畫面上（文字框中心照 `look.x`、`look.y`）。
void paintTextAt(
  ui.Canvas canvas,
  String text,
  TextLook look,
  Size frame, {
  String? family = 'notoSansTC',
}) {
  final layout = layoutText(text, look);
  final rect = textBoxRect(layout, look, frame);
  final scale = frame.width / textReferenceWidth;
  canvas.save();
  canvas.translate(rect.left - textPad * scale, rect.top - textPad * scale);
  paintText(canvas, text, look, scale: scale, family: family);
  canvas.restore();
}

/// 畫成透明背景的圖片（匯出時疊到影片上）。大小是
/// （框寬＋兩邊留邊）×（排版高＋兩邊留邊）× [scale]，無條件進位。
Future<ui.Image> renderTextImage(
  String text,
  TextLook look, {
  required double scale,
  String? family = 'notoSansTC',
}) {
  _checkFont(look);
  final layout = _layout(text, look, family);
  final width = ((layout.width + 2 * textPad) * scale).ceil();
  final height = ((layout.height + 2 * textPad) * scale).ceil();
  // 大小的算法要跟 textImageRect 一樣（匯出用它算要疊在哪裡）
  final recorder = ui.PictureRecorder();
  paintText(ui.Canvas(recorder), text, look, scale: scale, family: family);
  return recorder.endRecording().toImage(width, height);
}
