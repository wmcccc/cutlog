import 'dart:convert';

/// FNV-1a 64 位元：拿一段文字取檔名／資料夾名用。
/// 不用 `hashCode`，它不保證重開 app 後一樣。
String stableHash(String text) => stableHashBytes(utf8.encode(text));

/// 同一個算法，吃位元組（字型檔的 id 用它，算法不能改，不然舊存檔對不上）。
String stableHashBytes(List<int> bytes) {
  var h = 0xcbf29ce484222325;
  for (final byte in bytes) {
    h = (h ^ byte) * 0x100000001b3;
  }
  return h.toUnsigned(63).toRadixString(16);
}
