// 內建字型的授權：SIL OFL 要求每一份字型都附著版權聲明和授權全文，
// 登記到 Flutter 的 LicenseRegistry，之後設定頁（第 9 步）才有東西可以列。
import 'package:app/media/font_license.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('登記後，授權清單裡有 Noto Sans TC，內容有版權聲明和 OFL 全文', () async {
    registerFontLicenses();
    final entries = await LicenseRegistry.licenses.toList();
    final noto = entries.where((e) => e.packages.contains('Noto Sans TC'));
    expect(noto, hasLength(1));
    final text = noto.single.paragraphs.map((p) => p.text).join('\n');
    expect(text, contains('Copyright'));
    expect(text, contains('Adobe'));
    expect(text, contains('SIL OPEN FONT LICENSE Version 1.1'));
    expect(text, contains('PERMISSION & CONDITIONS'));
  });

  test('授權檔打得開、不是空的（打包進 app 的那份）', () async {
    final text = await loadFontLicenseText();
    expect(text.length, greaterThan(3000));
  });
}
