import 'package:app/logic/zoom.dart';
import 'package:flutter_test/flutter_test.dart';

double zoom(
  double upward, {
  double min = 1,
  double max = 8,
  double full = 300,
}) => zoomForDrag(upward, minZoom: min, maxZoom: max, fullDistance: full);

void main() {
  test('還沒滑：1 倍', () => expect(zoom(0), 1));
  test('滑一半：1 倍和最大倍數的中間', () => expect(zoom(150), 4.5));
  test('滑滿：最大倍數', () => expect(zoom(300), 8));
  test('滑超過：停在最大倍數', () => expect(zoom(9999), 8));
  test('往下滑到起點以下：停在 1 倍', () => expect(zoom(-500), 1));
  test('滑上去再滑回來，倍數只看目前位置', () {
    expect(zoom(300), 8);
    expect(zoom(0), 1);
  });
  test('相機有超廣角（最小 0.6 倍）：起點還是 1 倍', () {
    expect(zoom(0, min: 0.6), 1);
    expect(zoom(-500, min: 0.6), 1);
  });
  test('相機不能變焦（最小 = 最大 = 1）：永遠 1 倍', () {
    expect(zoom(200, max: 1), 1);
  });
  test('相機最小倍數大於 1：起點是最小倍數', () {
    expect(zoom(0, min: 2, max: 4), 2);
  });
  test('相機整個範圍都小於 1 倍（0.5～0.8）：起點取最接近 1 的 0.8', () {
    expect(zoom(0, min: 0.5, max: 0.8), 0.8);
    expect(zoom(300, min: 0.5, max: 0.8), 0.8);
  });
  test('越往上滑倍數只會變大或不變（不會倒退）', () {
    var last = 0.0;
    for (var d = -50.0; d <= 350; d += 0.5) {
      final z = zoom(d);
      expect(z, greaterThanOrEqualTo(last), reason: '距離 $d');
      last = z;
    }
  });
  test('倍數永遠在相機範圍內', () {
    for (var d = -1000.0; d <= 1000; d += 7.3) {
      final z = zoom(d, min: 0.6, max: 10);
      expect(z, inInclusiveRange(0.6, 10), reason: '距離 $d');
    }
  });
  test('最大倍數不是整數', () {
    expect(zoom(300, max: 7.999), 7.999);
  });
  test('拿到的數字不合理就丟錯，不默默用預設值', () {
    for (final bad in <void Function()>[
      () => zoom(double.nan),
      () => zoom(double.infinity),
      () => zoom(0, min: 0),
      () => zoom(0, min: double.nan),
      () => zoom(0, min: 3, max: 2),
      () => zoom(0, max: double.infinity),
      () => zoom(0, full: 0),
      () => zoom(0, full: -1),
      () => zoom(0, full: double.nan),
    ]) {
      expect(bad, throwsArgumentError);
    }
  });
}
