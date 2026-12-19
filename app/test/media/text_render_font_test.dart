// 匯入字型畫出來要真的用到那個字型。FontLoader 對壞檔不報錯（手機實測），
// 所以只能看畫出來的像素有沒有變，不能看有沒有丟錯。
import 'dart:io';
import 'dart:typed_data';

import 'package:app/logic/text_item.dart';
import 'package:app/media/text_fonts.dart';
import 'package:app/media/text_render.dart';
import 'package:flutter_test/flutter_test.dart';

import 'text_render_draw.dart';

Future<void> load(String family, Uint8List bytes) =>
    loadedFonts.load(family, bytes);

Uint8List fixture(String name) =>
    File('test/fixtures/fonts/$name').readAsBytesSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await load(
      'notoSansTC',
      File('assets/fonts/NotoSansTC-Regular.otf').readAsBytesSync(),
    ); // 登記處不管它（思源黑體永遠算載入），這行只是讓測試環境有這個字型
    await load('u_a1', fixture('t.ttf'));
    await load('u_a2', fixture('t.otf'));
    await load('u_a3', fixture('t.ttc'));
    await load('u_a4', fixture('t.woff'));
  });

  const text = 'Hello Wmi';
  TextLook look(String font) => TextLook(font: font, shadow: false);

  test('四種格式畫出來都跟思源黑體不一樣（真的用到匯入的字型）', () async {
    final noto = (await draw(text, look('notoSansTC'))).bytes;
    for (final id in ['u_a1', 'u_a2', 'u_a3', 'u_a4']) {
      expect((await draw(text, look(id))).bytes, isNot(noto), reason: id);
    }
  });

  test('ttf、ttc 第 0 個、woff 是同一個字型：畫出來一模一樣', () async {
    final ttf = (await draw(text, look('u_a1'))).bytes;
    expect((await draw(text, look('u_a3'))).bytes, ttf);
    expect((await draw(text, look('u_a4'))).bytes, ttf);
    expect((await draw(text, look('u_a2'))).bytes, isNot(ttf));
  });

  test('字型沒有的字（中文）由思源黑體補，不是缺字方塊', () async {
    final imported = (await draw('你', look('u_a1'))).bytes;
    final noto = (await draw('你', look('notoSansTC'))).bytes;
    expect(imported, noto);
  });

  test('沒載入的字型（原檔不見）：整句用思源黑體畫，跟思源黑體一模一樣', () async {
    final lost = (await draw(text, look('u_dead'))).bytes;
    expect(lost, (await draw(text, look('notoSansTC'))).bytes);
  });

  test('預覽和匯出圖排出一樣的行數和寬度', () async {
    const long = TextLook(font: 'u_a1', width: 0.3);
    final layout = layoutText('Hello Wmi Hello Wmi Hello Wmi', long);
    final image = await renderTextImage(
      'Hello Wmi Hello Wmi Hello Wmi',
      long,
      scale: 1,
    );
    expect(layout.lines, greaterThan(1));
    expect(image.width, ((layout.width + 2 * textPad)).ceil());
  });

  test('font 名稱寫法不對：丟錯，不默默換字型', () {
    expect(
      () => layoutText('x', const TextLook(font: 'U_ABC')),
      throwsA(isA<TextException>()),
    );
  });
}
