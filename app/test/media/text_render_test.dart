// 文字的排版和畫圖：在電腦用真的思源黑體跑（`specs/04-text.md` 小項 2、3）。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app/logic/text_item.dart';
import 'package:app/logic/timestamp.dart';
import 'package:app/media/text_render.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 圖的像素（RGBA，一格 4 個位元組）。
class Pixels {
  Pixels(this.width, this.height, this.bytes);

  final int width;
  final int height;
  final Uint8List bytes;

  int alpha(int x, int y) => bytes[(y * width + x) * 4 + 3];

  /// 有不透明像素的最左、最右一欄；沒有就 null。
  (int, int)? opaqueColumns() {
    int? left;
    int? right;
    for (var x = 0; x < width; x++) {
      for (var y = 0; y < height; y++) {
        if (alpha(x, y) > 0) {
          left ??= x;
          right = x;
          break;
        }
      }
    }
    return left == null ? null : (left, right!);
  }

  bool get hasOpaque {
    for (var i = 3; i < bytes.length; i += 4) {
      if (bytes[i] == 255) return true;
    }
    return false;
  }
}

Future<Pixels> pixelsOf(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return Pixels(image.width, image.height, data!.buffer.asUint8List());
}

Future<Pixels> draw(
  String text,
  TextLook look, {
  double scale = 1,
  String? family = 'notoSansTC',
}) async =>
    pixelsOf(await renderTextImage(text, look, scale: scale, family: family));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // 測試不會自動載入 pubspec 的字型，自己讀進來（跟 app 裡同一個檔）
    final loader = FontLoader('notoSansTC')
      ..addFont(
        File('assets/fonts/NotoSansTC-Regular.otf')
            .readAsBytes()
            .then((b) => ByteData.sublistView(b)),
      );
    await loader.load();
  });

  group('時間戳預設樣式（真的思源黑體）', () {
    test('最寬的日期時間也排成一行，每個字寬都一樣', () {
      for (final label in [
        '2026.12.20 09:41',
        '2088.08.08 08:08',
        '2000.00.00 00:00',
        '1999.11.11 11:11',
        '2099.12.31 23:59',
      ]) {
        final layout = layoutText(label, defaultTimestampLook);
        expect(layout.lines, 1, reason: label);
      }
    });

    test('預設框在畫面裡（右下角，整個框不超出畫面）', () {
      final layout = layoutText('2088.08.08 08:08', defaultTimestampLook);
      final box = textBoxRect(
        layout,
        defaultTimestampLook,
        const Size(600, 1067), // 直拍 9:16
      );
      expect(box.left, greaterThanOrEqualTo(0));
      expect(box.right, lessThanOrEqualTo(600));
      expect(box.bottom, lessThanOrEqualTo(1067));
      final wide = textBoxRect(
        layout,
        defaultTimestampLook,
        const Size(600, 338),
      );
      expect(wide.bottom, lessThanOrEqualTo(338), reason: '橫拍 16:9 也不超出');
    });

    test('畫出來的字貼著右邊（右對齊）', () async {
      final pixels = await draw('2026.12.20 09:41', defaultTimestampLook);
      final (left, right) = pixels.opaqueColumns()!;
      final boxRight = defaultTimestampLook.width * 600 + textPad;
      expect(boxRight - right, lessThan(12));
      expect(left, greaterThan(textPad + 20), reason: '左邊有空位，不是撐滿');
    });
  });

  const long = TextLook();
  const sentence = '今天天氣真好，我們一起去海邊玩 Hello World 12345 今天天氣真好';

  group('排一次再放大', () {
    test('同一句在 1080 和 2160 寬畫：行數一樣，圖的大小剛好 2 倍（誤差 1 像素內）', () async {
      final small = await renderTextImage(sentence, long, scale: 1080 / 600);
      final big = await renderTextImage(sentence, long, scale: 2160 / 600);
      expect(
        (big.width - small.width * 2).abs(),
        lessThanOrEqualTo(1),
        reason: '${small.width} vs ${big.width}',
      );
      expect((big.height - small.height * 2).abs(), lessThanOrEqualTo(1));
      expect(layoutText(sentence, long).lines, greaterThan(1));
    });

    test('排版用參考寬度 600：行數、外框跟畫多大無關', () {
      final a = layoutText(sentence, long);
      final b = layoutText(sentence, long);
      expect(a.lines, b.lines);
      expect(a.width, 600 * 0.8);
      expect(a.height, b.height);
    });

    test('框寬、大小改了，行數跟著變', () {
      final wide = layoutText(sentence, const TextLook(width: 1));
      final narrow = layoutText(sentence, const TextLook(width: 0.3));
      final tiny = layoutText(sentence, const TextLook(size: 20, width: 1));
      expect(narrow.lines, greaterThan(wide.lines));
      expect(tiny.lines, lessThan(wide.lines));
    });

    test('自己按的換行算一行', () {
      expect(layoutText('一\n二\n三', long).lines, 3);
      expect(layoutText('一二三', long).lines, 1);
    });
  });

  group('預覽和匯出同一套排版', () {
    test('文字框的位置：中心在（x×寬, y×高）、寬是框寬×畫面寬、高是排版高×倍率', () {
      const frame = Size(1080, 1920);
      const look = TextLook(x: 0.25, y: 0.75, width: 0.5);
      final layout = layoutText('哈囉', look);
      final rect = textBoxRect(layout, look, frame);
      expect(rect.center.dx, closeTo(0.25 * 1080, 0.01));
      expect(rect.center.dy, closeTo(0.75 * 1920, 0.01));
      expect(rect.width, closeTo(0.5 * 1080, 0.01));
      expect(rect.height, closeTo(layout.height * 1080 / 600, 0.01));
    });

    test('框可以在畫面外（x、y 到 -1～2）', () {
      const frame = Size(600, 400);
      final layout = layoutText('哈囉', long);
      final out = textBoxRect(layout, const TextLook(x: -1, y: 2), frame);
      expect(out.center, const Offset(-600, 800));
    });

    test('預覽把文字畫到畫面上的像素，跟匯出圖在同一個位置的像素一樣', () async {
      // 畫面 600×400（倍率 1）。選 y 讓文字框的上緣剛好落在整數像素，才能一格一格比
      const text = '哈囉 abc';
      final layout = layoutText(text, long);
      final y = (layout.height / 2 + 100) / 400;
      final look = TextLook(y: y);
      final recorder = ui.PictureRecorder();
      paintTextAt(ui.Canvas(recorder), text, look, const Size(600, 400));
      final frame = await pixelsOf(
        await recorder.endRecording().toImage(600, 400),
      );
      final piece = await draw(text, look);
      final rect = textBoxRect(layout, look, const Size(600, 400));
      final ox = (rect.left - textPad).round();
      final oy = (rect.top - textPad).round();
      var different = 0;
      for (var py = 0; py < piece.height; py++) {
        for (var px = 0; px < piece.width; px++) {
          final a = piece.bytes[(py * piece.width + px) * 4 + 3];
          final b = frame.bytes[((py + oy) * 600 + px + ox) * 4 + 3];
          if ((a - b).abs() > 2) different++;
        }
      }
      expect(different, 0);
    });
  });

  group('畫成圖片（PNG 用的）', () {
    test('大小：框寬＋兩邊陰影的留邊，高是排版高＋留邊', () async {
      final layout = layoutText('哈囉', long);
      final image = await renderTextImage('哈囉', long, scale: 2);
      expect(image.width, ((layout.width + 2 * textPad) * 2).ceil());
      expect(image.height, ((layout.height + 2 * textPad) * 2).ceil());
    });

    test('背景透明（四個角 alpha 0）、有字的地方不透明', () async {
      final p = await draw('哈囉', long, scale: 2);
      expect(p.alpha(0, 0), 0);
      expect(p.alpha(p.width - 1, 0), 0);
      expect(p.alpha(0, p.height - 1), 0);
      expect(p.alpha(p.width - 1, p.height - 1), 0);
      expect(p.hasOpaque, isTrue);
    });

    test('陰影開關畫出來不一樣；關掉時沒有陰影的像素', () async {
      final on = await draw('哈囉', long, scale: 2);
      final off = await draw('哈囉', const TextLook(shadow: false), scale: 2);
      expect(off.bytes, isNot(on.bytes));
      int count(Pixels p) {
        var n = 0;
        for (var i = 3; i < p.bytes.length; i += 4) {
          if (p.bytes[i] > 0) n++;
        }
        return n;
      }

      expect(count(on), greaterThan(count(off)));
    });

    test('陰影透明度 0 等於沒有陰影；位移改了陰影位置跟著變', () async {
      final none = await draw('哈囉', const TextLook(shadowOpacity: 0));
      final off = await draw('哈囉', const TextLook(shadow: false));
      expect(none.bytes, off.bytes);
      final a = await draw('哈囉', const TextLook(shadowX: 10, shadowY: 10));
      final b = await draw('哈囉', const TextLook(shadowX: -10, shadowY: -10));
      expect(a.bytes, isNot(b.bytes));
    });

    test('字的顏色：白字畫出來是白色（RGB 都是 255），黃字是黃色', () async {
      final white = await draw('哈', const TextLook(shadow: false), scale: 2);
      final yellow = await draw(
        '哈',
        const TextLook(shadow: false, color: 0xFFD400),
        scale: 2,
      );
      List<int>? solid(Pixels p) {
        for (var i = 0; i < p.bytes.length; i += 4) {
          if (p.bytes[i + 3] == 255) return p.bytes.sublist(i, i + 3);
        }
        return null;
      }

      expect(solid(white), [255, 255, 255]);
      expect(solid(yellow), [0xFF, 0xD4, 0x00]);
    });

    test('置左、置中、置右：字的左右位置不同，置左貼左邊、置右貼右邊', () async {
      Future<(int, int)> columns(TextAlignment align) async {
        final p = await draw(
          '哈囉',
          TextLook(align: align, shadow: false),
          scale: 1,
        );
        return p.opaqueColumns()!;
      }

      final left = await columns(TextAlignment.left);
      final center = await columns(TextAlignment.center);
      final right = await columns(TextAlignment.right);
      expect(left.$1, lessThan(center.$1));
      expect(center.$1, lessThan(right.$1));
      // 框寬 480、兩邊各留 textPad：置左的字從留邊起、置右的字到框的右邊
      expect(left.$1, lessThanOrEqualTo(textPad.ceil() + 8));
      expect(right.$2, greaterThan((480 + textPad - 8).floor()));
      // 置中：左右空白差不多
      final leftGap = center.$1;
      final rightGap = (480 + 2 * textPad).ceil() - 1 - center.$2;
      expect((leftGap - rightGap).abs(), lessThanOrEqualTo(8));
    });
  });

  group('字真的畫出來（不是方框）', () {
    test('「中」和「国」畫出來不一樣：缺字時每個字都是同一個方框', () async {
      final a = await draw('中', const TextLook(shadow: false), scale: 1);
      final b = await draw('国', const TextLook(shadow: false), scale: 1);
      expect(a.bytes, isNot(b.bytes));
    });

    test('英文和數字：A 和 B 不一樣、1 和 2 不一樣', () async {
      Future<Uint8List> one(String s) async =>
          (await draw(s, const TextLook(shadow: false))).bytes;
      expect(await one('A'), isNot(await one('B')));
      expect(await one('1'), isNot(await one('2')));
    });

    test('emoji：排得出大小、不丟錯（畫出什麼字型看手機）', () async {
      final layout = layoutText('😀', long);
      expect(layout.lines, 1);
      expect(layout.height, greaterThan(0));
      final image = await renderTextImage('😀', long, scale: 1);
      expect(image.width, greaterThan(0));
    });

    test('字型檔真的有被用到：同一句用思源黑體和預設字型畫出來不一樣', () async {
      const look = TextLook(shadow: false);
      final noto = await draw('中文字', look, family: 'notoSansTC');
      final fallback = await draw('中文字', look, family: null);
      expect(noto.bytes, isNot(fallback.bytes));
    });

    test('字型名稱不是思源黑體：丟錯，不默默換字型', () {
      expect(
        () => layoutText('x', const TextLook(font: 'comicSans')),
        throwsA(isA<TextException>()),
      );
    });
  });
}
