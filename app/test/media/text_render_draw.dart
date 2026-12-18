// 文字畫圖測試共用：把畫出來的圖轉成像素。
import 'dart:ui' as ui;

import 'package:app/logic/text_item.dart';
import 'package:app/media/text_render.dart';
import 'package:flutter/services.dart';

/// 圖的像素（RGBA，一格 4 個位元組）。
class Pixels {
  Pixels(this.width, this.height, this.bytes);

  final int width;
  final int height;
  final Uint8List bytes;

  int alpha(int x, int y) => bytes[(y * width + x) * 4 + 3];

  /// 有不透明像素的最左、最右一欄；沒有就 null。
  (int, int)? opaqueColumns() {
    int? left;
    int? right;
    for (var x = 0; x < width; x++) {
      for (var y = 0; y < height; y++) {
        if (alpha(x, y) > 0) {
          left ??= x;
          right = x;
          break;
        }
      }
    }
    return left == null ? null : (left, right!);
  }

  bool get hasOpaque {
    for (var i = 3; i < bytes.length; i += 4) {
      if (bytes[i] == 255) return true;
    }
    return false;
  }
}

Future<Pixels> pixelsOf(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return Pixels(image.width, image.height, data!.buffer.asUint8List());
}

Future<Pixels> draw(String text, TextLook look, {double scale = 1}) async =>
    pixelsOf(await renderTextImage(text, look, scale: scale));
