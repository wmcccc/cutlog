import 'package:app/logic/clip_kind.dart';
import 'package:app/logic/frame_time.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('clipSecondsLabel（案例 24、94）', () {
    test('289 格 = 4.8 秒', () => expect(clipSecondsLabel(289), '4.8'));
    test('10 格 = 0.2', () => expect(clipSecondsLabel(10), '0.2'));
    test('1 格 = 0.0', () => expect(clipSecondsLabel(1), '0.0'));
    test('3600 格 = 60.0', () => expect(clipSecondsLabel(3600), '60.0'));
    test('59.95 秒（3597 格）= 60.0', () => expect(clipSecondsLabel(3597), '60.0'));
    test('剛好差一點進位：3 格 = 0.1，2 格 = 0.0', () {
      expect(clipSecondsLabel(3), '0.1');
      expect(clipSecondsLabel(2), '0.0');
    });
    test('超過 1 分鐘也不當掉', () => expect(clipSecondsLabel(7200), '120.0'));
  });

  group('clipKindOf（案例 24、96）', () {
    test('rec_ 是錄影、video_ 是匯入', () {
      expect(clipKindOf('/a/videos/rec_123.mp4'), ClipKind.recorded);
      expect(clipKindOf('/a/videos/video_123.mp4'), ClipKind.imported);
    });

    test('其他檔名、路徑不在 app 資料夾、沒有斜線：標「?」不當掉', () {
      expect(clipKindOf('/sdcard/DCIM/a.mp4'), ClipKind.unknown);
      expect(clipKindOf('a.mp4'), ClipKind.unknown);
      expect(clipKindOf(''), ClipKind.unknown);
      expect(clipKindLabel(ClipKind.unknown), '?');
    });

    test('相簿位置是匯入的（115），不管後面長什麼樣', () {
      expect(clipKindOf('content://media/picker/1/media/9'), ClipKind.imported);
      expect(clipKindOf('content://x/rec_1.mp4'), ClipKind.imported);
    });

    test('路徑裡有 rec_ 資料夾但檔名不是 → 不算', () {
      expect(clipKindOf('/rec_x/a.mp4'), ClipKind.unknown);
    });
  });
}
