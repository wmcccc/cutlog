/// 長按換順序時，格子縮成同樣大的方塊：手指位置怎麼換算成第幾個位置、靠邊怎麼捲。
library;

import 'dart:math';

/// 換順序時每個方塊的寬度。
const double reorderTileWidth = 64;

/// 手指離畫面左右邊緣多近（點）開始自動捲。
const double reorderEdgeZone = 60;

/// 自動捲動最快一次捲幾點（每 16 毫秒左右一次）。
const double reorderMaxScroll = 14;

/// 被拖方塊的中心在方塊列（從 0 算起）的水平位置 [centerX]，放開會變成第幾個（從 0 算起，共 [count] 個）。
/// 剛好在交界算後面那個；超出兩端夾在頭尾。
int reorderIndexAt(double centerX, int count) {
  if (count <= 0) throw ArgumentError.value(count, 'count', '至少要有 1 段');
  return (centerX / reorderTileWidth).floor().clamp(0, count - 1);
}

/// 手指在畫面上的水平位置 [fingerX]（0～[viewport]）要捲多少點：負的往左、正的往右。
/// 離邊緣 [reorderEdgeZone] 以內才捲，越靠邊越快；捲到頭（[pixels] 到 0 或 [maxScroll]）就不超過。
double autoScrollDelta(
  double fingerX,
  double viewport, {
  required double pixels,
  required double maxScroll,
}) {
  double speed = 0;
  if (fingerX < reorderEdgeZone) {
    speed =
        -reorderMaxScroll *
        min(1, (reorderEdgeZone - fingerX) / reorderEdgeZone);
  } else if (fingerX > viewport - reorderEdgeZone) {
    speed =
        reorderMaxScroll *
        min(1, (fingerX - (viewport - reorderEdgeZone)) / reorderEdgeZone);
  }
  if (speed < 0) return max(speed, -pixels);
  return min(speed, maxScroll - pixels);
}
