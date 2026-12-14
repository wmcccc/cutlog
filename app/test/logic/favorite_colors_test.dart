import 'package:app/logic/favorite_colors.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('收藏常用色', () {
    test('加在最後面（最新的）', () {
      expect(addFavorite([0xFF0000], 0x00FF00), [0xFF0000, 0x00FF00]);
    });

    test('同一個顏色不重複，清單不變（順序也不變）', () {
      expect(addFavorite([0xFF0000, 0x00FF00], 0xFF0000), [0xFF0000, 0x00FF00]);
    });

    test('最多 36 個：第 37 個擠掉最舊的', () {
      final full = [for (var i = 0; i < 36; i++) i];
      expect(full.length, maxFavoriteColors);
      final next = addFavorite(full, 0xABCDEF);
      expect(next.length, 36);
      expect(next.first, 1);
      expect(next.last, 0xABCDEF);
    });

    test('剛好 36 個時再加已有的顏色：什麼都不變', () {
      final full = [for (var i = 0; i < 36; i++) i];
      expect(addFavorite(full, 5), full);
    });

    test('刪掉一個；沒有的顏色就不變', () {
      expect(removeFavorite([1, 2, 3], 2), [1, 3]);
      expect(removeFavorite([1, 2, 3], 9), [1, 2, 3]);
    });

    test('不改傳進來的清單', () {
      final list = [1, 2];
      addFavorite(list, 3);
      removeFavorite(list, 1);
      expect(list, [1, 2]);
    });

    test('顏色超出 0x000000～0xFFFFFF 丟錯', () {
      expect(() => addFavorite([], -1), throwsArgumentError);
      expect(() => addFavorite([], 0x1000000), throwsArgumentError);
    });
  });

  group('存檔格式（JSON 字串陣列，最舊的在前）', () {
    test('存了再讀出來一樣', () {
      final list = [0xFF0000, 0x00000A, 0xFFFFFF];
      expect(encodeFavorites(list), '["#FF0000","#00000A","#FFFFFF"]');
      expect(decodeFavorites(encodeFavorites(list)), list);
    });

    test('空清單', () {
      expect(decodeFavorites(encodeFavorites([])), isEmpty);
    });

    test('壞資料報錯，訊息寫出第幾個、是什麼', () {
      void bad(String json, String expected) {
        expect(
          () => decodeFavorites(json),
          throwsA(
            isA<FavoriteColorsException>().having(
              (e) => e.message,
              'message',
              contains(expected),
            ),
          ),
          reason: json,
        );
      }

      bad('not json', '不是 JSON');
      bad('{}', '不是陣列');
      bad('[1]', '第 1 個常用色');
      bad('["red"]', '第 1 個常用色');
      bad('["#FF0000","#GG0000"]', '第 2 個常用色');
      bad('["#ff0000"]', '第 1 個常用色');
      bad('["#FF0000","#FF0000"]', '第 2 個常用色');
      bad(
        '[${[for (var i = 0; i < 37; i++) '"#0000${i.toRadixString(16).padLeft(2, '0').toUpperCase()}"'].join(',')}]',
        '最多 36',
      );
    });
  });
}
