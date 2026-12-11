import 'dart:convert';

/// FNV-1a 64 位元：拿一段文字取檔名／資料夾名用。
/// 不用 `hashCode`，它不保證重開 app 後一樣。
String stableHash(String text) {
  var h = 0xcbf29ce484222325;
  for (final byte in utf8.encode(text)) {
    h = (h ^ byte) * 0x100000001b3;
  }
  return h.toUnsigned(63).toRadixString(16);
}
