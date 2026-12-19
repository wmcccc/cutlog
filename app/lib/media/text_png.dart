/// 把一句文字畫成透明背景的 PNG 檔（匯出時由 FFmpeg 疊上去）。
library;

import 'dart:io';
import 'dart:ui' as ui;

import '../logic/text_item.dart';
import 'text_render.dart';

/// 畫 [text] 並存成 [path]；[scale] 是匯出畫面寬 ÷ 參考寬度。
/// 字型不認得丟 [TextException]；寫不進去的錯誤照原樣往外丟，不吞掉。
typedef TextPngWriter = Future<void> Function(
  String text,
  TextLook look, {
  required double scale,
  required String path,
});

/// 真的畫圖並寫檔。
Future<void> writeTextPng(
  String text,
  TextLook look, {
  required double scale,
  required String path,
}) async {
  final image = await renderTextImage(text, look, scale: scale);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('文字圖片轉成 PNG 失敗（回傳 null）');
    await File(path).writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      flush: true,
    );
  } finally {
    image.dispose();
  }
}
