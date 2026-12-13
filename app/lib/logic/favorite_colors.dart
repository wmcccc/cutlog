/// 常用色：最多 [maxFavoriteColors] 個，最舊的在前面。不屬於時間軸，
/// 存在資料庫另一列（`docs/decisions.md`「文字」）。
library;

import 'dart:convert';

import 'text_color.dart';

const int maxFavoriteColors = 36;

class FavoriteColorsException implements Exception {
  const FavoriteColorsException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 收藏 [color]（0xRRGGBB）。已經有就原樣不動；滿了就擠掉最舊的。
List<int> addFavorite(List<int> list, int color) {
  if (color < 0 || color > 0xFFFFFF) {
    throw ArgumentError.value(color, 'color', '顏色要在 0x000000～0xFFFFFF');
  }
  if (list.contains(color)) return List.of(list);
  final next = [...list, color];
  return next.length > maxFavoriteColors
      ? next.sublist(next.length - maxFavoriteColors)
      : next;
}

List<int> removeFavorite(List<int> list, int color) => [
  for (final c in list)
    if (c != color) c,
];

String encodeFavorites(List<int> list) =>
    jsonEncode([for (final c in list) colorHex(c)]);

/// 讀存檔。壞資料丟 [FavoriteColorsException]，不當成「沒有常用色」。
List<int> decodeFavorites(String json) {
  final Object? raw;
  try {
    raw = jsonDecode(json);
  } on FormatException catch (e) {
    throw FavoriteColorsException('常用色存檔不是 JSON：$e');
  }
  if (raw is! List) {
    throw FavoriteColorsException('常用色存檔不是陣列：$raw');
  }
  if (raw.length > maxFavoriteColors) {
    throw FavoriteColorsException(
      '常用色存檔有 ${raw.length} 個，最多 $maxFavoriteColors 個',
    );
  }
  final result = <int>[];
  final pattern = RegExp(r'^#[0-9A-F]{6}$');
  for (var i = 0; i < raw.length; i++) {
    final value = raw[i];
    if (value is! String || !pattern.hasMatch(value)) {
      throw FavoriteColorsException('第 ${i + 1} 個常用色不是 #RRGGBB（大寫）：$value');
    }
    final color = int.parse(value.substring(1), radix: 16);
    if (result.contains(color)) {
      throw FavoriteColorsException('第 ${i + 1} 個常用色重複了：$value');
    }
    result.add(color);
  }
  return result;
}
