/// 按住錄影鈕上下滑時，要放大幾倍。
library;

/// [upward] 是手指比按下的位置往上移了多少（往下是負的）；
/// 往上移 [fullDistance] 就到相機的最大倍數 [maxZoom]。
/// 起點是 1 倍（相機不支援 1 倍時取最接近的），滑到起點以下停在起點。
double zoomForDrag(
  double upward, {
  required double minZoom,
  required double maxZoom,
  required double fullDistance,
}) {
  if (!upward.isFinite) {
    throw ArgumentError.value(upward, 'upward', '滑動距離必須是有限的數字');
  }
  if (!minZoom.isFinite ||
      !maxZoom.isFinite ||
      minZoom <= 0 ||
      maxZoom < minZoom) {
    throw ArgumentError('相機回報的變焦範圍不合理：$minZoom～$maxZoom');
  }
  if (!fullDistance.isFinite || fullDistance <= 0) {
    throw ArgumentError.value(fullDistance, 'fullDistance', '必須大於 0');
  }
  final base = 1.0.clamp(minZoom, maxZoom);
  final part = (upward / fullDistance).clamp(0.0, 1.0);
  if (part == 1) return maxZoom; // 避免小數誤差差一點點到不了最大值
  return base + (maxZoom - base) * part;
}
