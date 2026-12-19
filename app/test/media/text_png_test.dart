// 匯出用的文字圖片：位置、大小、PNG 檔（`docs/archive/04-text.md` 小項 3，電腦用真字型跑）。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app/logic/text_item.dart';
import 'package:app/media/text_png.dart';
import 'package:app/media/text_render.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const sentence = '今天天氣真好，我們一起去海邊玩 Hello World 12345 今天天氣真好';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final loader = FontLoader('notoSansTC')
      ..addFont(
        File('assets/fonts/NotoSansTC-Regular.otf')
            .readAsBytes()
            .then((b) => ByteData.sublistView(b)),
      );
    await loader.load();
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('cutlog_png_'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('圖片放在匯出畫面的哪裡', () {
    test('跟預覽用同一個文字框：圖片左上角 = 文字框左上角 − 留邊，差不超過 1 像素', () {
      const look = TextLook(x: 0.3, y: 0.7);
      const frame = Size(1920, 1080);
      final layout = layoutText(sentence, look);
      final rect = textImageRect(layout, look, frame);
      final box = textBoxRect(layout, look, frame);
      final scale = frame.width / textReferenceWidth;
      expect(
        (rect.x - (box.left - textPad * scale)).abs(),
        lessThanOrEqualTo(1),
      );
      expect(
        (rect.y - (box.top - textPad * scale)).abs(),
        lessThanOrEqualTo(1),
      );
    });

    test('大小跟真的畫出來的圖一樣（1080、2160 寬都是）', () async {
      const look = TextLook();
      for (final width in [1080.0, 2160.0]) {
        final frame = Size(width, width * 16 / 9);
        final rect = textImageRect(layoutText(sentence, look), look, frame);
        final image = await renderTextImage(
          sentence,
          look,
          scale: width / textReferenceWidth,
        );
        expect((rect.width, rect.height), (image.width, image.height));
      }
    });

    test('1080 和 2160 寬：位置和大小剛好 2 倍（差 1 像素內）；直的畫面也對', () {
      const look = TextLook(x: 0.25, y: 0.8);
      final layout = layoutText(sentence, look);
      final small = textImageRect(layout, look, const Size(1080, 1920));
      final big = textImageRect(layout, look, const Size(2160, 3840));
      expect((big.x - small.x * 2).abs(), lessThanOrEqualTo(2));
      expect((big.y - small.y * 2).abs(), lessThanOrEqualTo(2));
      expect((big.width - small.width * 2).abs(), lessThanOrEqualTo(1));
      expect((big.height - small.height * 2).abs(), lessThanOrEqualTo(1));
    });

    test('x 照寬、y 照高：位置對畫面寬高的差距不超過 1%（對預覽文字框中心）', () {
      const look = TextLook(x: 0.5, y: 0.5);
      const frame = Size(720, 1280);
      final layout = layoutText(sentence, look);
      final rect = textImageRect(layout, look, frame);
      final centerX = rect.x + rect.width / 2;
      final centerY = rect.y + rect.height / 2;
      expect((centerX - 0.5 * frame.width).abs(), lessThan(frame.width * 0.01));
      expect(
        (centerY - 0.5 * frame.height).abs(),
        lessThan(frame.height * 0.01),
      );
    });

    test('拖到畫面外：座標是負數', () {
      const look = TextLook(x: -1, y: -1);
      final rect = textImageRect(
        layoutText(sentence, look),
        look,
        const Size(1920, 1080),
      );
      expect(rect.x, lessThan(0));
      expect(rect.y, lessThan(0));
    });
  });

  group('畫成 PNG 檔', () {
    test('檔案存在、是 PNG、大小跟 textImageRect 一樣，四角透明、有字的地方不透明', () async {
      const look = TextLook();
      const frame = Size(1080, 1920);
      final path = '${dir.path}/t.png';
      await writeTextPng(
        sentence,
        look,
        scale: frame.width / textReferenceWidth,
        path: path,
      );
      final bytes = File(path).readAsBytesSync();
      expect(bytes.sublist(1, 4), 'PNG'.codeUnits);
      final codec = await ui.instantiateImageCodec(bytes);
      final image = (await codec.getNextFrame()).image;
      final rect = textImageRect(layoutText(sentence, look), look, frame);
      expect((image.width, image.height), (rect.width, rect.height));
      final raw = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      int alpha(int x, int y) => raw.getUint8((y * image.width + x) * 4 + 3);
      expect(alpha(0, 0), 0);
      expect(alpha(image.width - 1, 0), 0);
      expect(alpha(0, image.height - 1), 0);
      expect(alpha(image.width - 1, image.height - 1), 0);
      var opaque = 0;
      for (var i = 3; i < raw.lengthInBytes; i += 4) {
        if (raw.getUint8(i) == 255) opaque++;
      }
      expect(opaque, greaterThan(100));
    });

    test('字型不認得：丟 TextException，不留檔案', () async {
      const look = TextLook(font: 'nope');
      final path = '${dir.path}/bad.png';
      await expectLater(
        writeTextPng('x', look, scale: 1, path: path),
        throwsA(isA<TextException>()),
      );
      expect(File(path).existsSync(), isFalse);
    });

    test('寫不進去（資料夾不存在）：錯誤往外丟，不吞掉', () async {
      await expectLater(
        writeTextPng(
          'x',
          const TextLook(),
          scale: 1,
          path: '${dir.path}/no/such/t.png',
        ),
        throwsA(isA<FileSystemException>()),
      );
    });
  });
}
