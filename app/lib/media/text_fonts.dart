/// 匯入的字型有沒有載進 Flutter。
///
/// 文字的畫法（`text_render.dart`）是一般函式，預覽和匯出共用，沒辦法自己問
/// riverpod，所以載入狀態放在這個登記處。字型沒載入（原檔不見、讀不到）時
/// Flutter 不會自己改用思源黑體（會用系統預設字型，手機實測前在電腦上是 Ahem），
/// 所以畫字時要明確改用思源黑體（[familyFor]）。
library;

import 'package:flutter/services.dart';

import '../logic/text_item.dart';

/// 把字型載進 Flutter。測試可以換成假的（畫面測試在假時鐘裡，真的載入會卡住）。
typedef FontLoadFunction = Future<void> Function(
  String family,
  Uint8List bytes,
);

Future<void> _flutterLoad(String family, Uint8List bytes) {
  final loader = FontLoader(family)
    ..addFont(Future.value(ByteData.sublistView(bytes)));
  return loader.load();
}

class LoadedFonts {
  final _loaded = <String>{};

  /// 真正載入的函式；只有測試會換。
  FontLoadFunction loadFunction = _flutterLoad;

  /// 這個字型畫得出來嗎（思源黑體永遠可以）。
  bool isLoaded(String id) => id == defaultTextFont || _loaded.contains(id);

  /// 載入 [bytes]，family 名稱就是 [id]。`FontLoader` 對壞檔不報錯，
  /// 所以呼叫前要先用 `checkFontBytes` 檢查。
  Future<void> load(String id, Uint8List bytes) async {
    await loadFunction(id, bytes);
    _loaded.add(id);
  }

  /// 標成沒載入（Flutter 沒辦法卸載已載入的字型，但畫字會改用思源黑體）。
  void forget(String id) => _loaded.remove(id);

  /// 畫 [font] 要用的 family：沒載入就用思源黑體。
  String familyFor(String font) => isLoaded(font) ? font : defaultTextFont;
}

/// 全 app 共用的載入狀態。
final LoadedFonts loadedFonts = LoadedFonts();
