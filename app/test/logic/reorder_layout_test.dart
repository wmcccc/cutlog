import 'package:app/logic/reorder_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const w = reorderTileWidth;

  group('放到第幾個位置 reorderIndexAt', () {
    test('被拖方塊的中心落在哪一格就放哪一格', () {
      for (var i = 0; i < 5; i++) {
        expect(reorderIndexAt(i * w + 1, 5), i, reason: '格$i 左緣');
        expect(reorderIndexAt(i * w + w / 2, 5), i, reason: '格$i 中間');
        expect(reorderIndexAt(i * w + w - 0.5, 5), i, reason: '格$i 右緣');
      }
    });

    test('剛好在兩格的交界：算後面那格', () {
      expect(reorderIndexAt(w, 5), 1);
    });

    test('超出兩端：夾在第一個和最後一個', () {
      expect(reorderIndexAt(-500, 5), 0);
      expect(reorderIndexAt(5 * w + 500, 5), 4);
    });

    test('只有 1 段永遠是 0', () {
      expect(reorderIndexAt(-5, 1), 0);
      expect(reorderIndexAt(900, 1), 0);
    });

    test('0 段：丟錯', () {
      expect(() => reorderIndexAt(0, 0), throwsArgumentError);
    });
  });

  group('靠邊自動捲動 autoScrollDelta', () {
    const view = 400.0;

    test('中間不捲', () {
      expect(autoScrollDelta(200, view, pixels: 100, maxScroll: 1000), 0);
      expect(
        autoScrollDelta(reorderEdgeZone, view, pixels: 100, maxScroll: 1000),
        0,
      );
    });

    test('靠左往左捲、靠右往右捲，越靠邊越快', () {
      final slow = autoScrollDelta(
        reorderEdgeZone - 10,
        view,
        pixels: 100,
        maxScroll: 1000,
      );
      final fast = autoScrollDelta(0, view, pixels: 100, maxScroll: 1000);
      expect(slow, lessThan(0));
      expect(fast, lessThan(slow));
      expect(fast, -reorderMaxScroll);
      final right = autoScrollDelta(view, view, pixels: 100, maxScroll: 1000);
      expect(right, reorderMaxScroll);
    });

    test('捲到頭就停，不超過範圍', () {
      expect(autoScrollDelta(0, view, pixels: 0, maxScroll: 1000), 0);
      expect(autoScrollDelta(view, view, pixels: 1000, maxScroll: 1000), 0);
      expect(autoScrollDelta(0, view, pixels: 3, maxScroll: 1000), -3);
      expect(autoScrollDelta(view, view, pixels: 995, maxScroll: 1000), 5);
    });

    test('手指在畫面外：照最快捲', () {
      expect(
        autoScrollDelta(-50, view, pixels: 500, maxScroll: 1000),
        -reorderMaxScroll,
      );
      expect(
        autoScrollDelta(view + 50, view, pixels: 500, maxScroll: 1000),
        reorderMaxScroll,
      );
    });
  });
}
