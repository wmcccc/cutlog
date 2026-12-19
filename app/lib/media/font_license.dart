/// 內建字型的授權（SIL OFL 1.1）。OFL 要求每一份字型都附著版權聲明和授權全文，
/// 這裡登記到 Flutter 的 [LicenseRegistry]，第 9 步做設定頁時再列出來給使用者看。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _licenseAsset = 'assets/fonts/OFL.txt';

/// 授權檔全文（版權聲明加 OFL）。
Future<String> loadFontLicenseText() => rootBundle.loadString(_licenseAsset);

/// 把思源黑體的授權登記到 [LicenseRegistry]。開 app 時呼叫一次。
void registerFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Noto Sans TC',
    ], await loadFontLicenseText());
  });
}
