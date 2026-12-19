import 'dart:io';
import 'dart:typed_data';

import 'package:app/logic/text_font.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List fixture(String name) =>
    File('test/fixtures/fonts/$name').readAsBytesSync();

/// 在 [bytes] 的 [at] 位置寫 32 位元（大端）。
Uint8List patch32(Uint8List bytes, int at, int value) {
  final copy = Uint8List.fromList(bytes);
  ByteData.sublistView(copy).setUint32(at, value);
  return copy;
}

Uint8List patch16(Uint8List bytes, int at, int value) {
  final copy = Uint8List.fromList(bytes);
  ByteData.sublistView(copy).setUint16(at, value);
  return copy;
}

void main() {
  group('收下的格式', () {
    for (final name in ['t.ttf', 't.otf', 't.ttc', 't.woff']) {
      test(name, () => checkFontBytes(fixture(name)));
    }
  });

  group('拒絕，並寫出原因', () {
    void rejects(Uint8List bytes, String reason) {
      expect(
        () => checkFontBytes(bytes),
        throwsA(
          isA<FontFormatException>().having(
            (e) => e.message,
            'message',
            contains(reason),
          ),
        ),
      );
    }

    test('woff2：不支援', () => rejects(fixture('t.woff2'), '.woff2'));
    test('純文字檔', () => rejects(fixture('bad_text.ttf'), '不是字型'));
    test('0 位元組', () => rejects(Uint8List(0), '空的'));
    test('只有 3 個位元組', () => rejects(Uint8List.fromList([0, 1, 0]), '太短'));
    test('截斷到 1/3', () => rejects(fixture('bad_trunc.ttf'), '不完整'));
    test('截斷在表格目錄中間', () {
      final ttf = fixture('t.ttf');
      rejects(Uint8List.sublistView(ttf, 0, 12 + 16 + 5), '不完整');
    });
    test('表格數量寫成很大的值', () {
      rejects(patch16(fixture('t.ttf'), 4, 0xFFFF), '不完整');
    });
    test('表格數量是 0', () {
      rejects(patch16(fixture('t.ttf'), 4, 0), '沒有任何表格');
    });
    test('表格位置超過檔案', () {
      // 第一個表格記錄：12 起，offset 在 +8
      rejects(patch32(fixture('t.ttf'), 12 + 8, 0x7FFFFFFF), '超出');
    });
    test('位置加長度超過整數範圍也擋下', () {
      var b = patch32(fixture('t.ttf'), 12 + 8, 0xFFFFFFF0);
      b = patch32(b, 12 + 12, 0xFFFFFFF0);
      rejects(b, '超出');
    });
    test('ttc 第 0 個字型的位置超出檔案', () {
      // 'ttcf'、版本、字型數，之後是位置清單
      rejects(patch32(fixture('t.ttc'), 12, 0x7FFFFFFF), '超出');
    });
    test('ttc 說有 0 個字型', () {
      rejects(patch32(fixture('t.ttc'), 8, 0), '沒有任何字型');
    });
    test('woff 檔頭的總長度跟實際不同', () {
      final woff = fixture('t.woff');
      rejects(patch32(woff, 8, woff.length + 10), '不完整');
    });
    test('woff 截斷', () {
      final woff = fixture('t.woff');
      rejects(Uint8List.sublistView(woff, 0, woff.length ~/ 2), '不完整');
    });
  });
}
