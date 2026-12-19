import 'package:flutter/widgets.dart';

/// 剪輯頁捲動區裡，預覽框最高可以多高（讓預覽整個看得到，不用捲）。
///
/// 預覽框原本最高是「螢幕高度的一半」，可是它放在捲動區裡，捲動區要先扣掉標題、
/// 下面的軌道、按鈕：直拍影片的預覽比捲動區高，下半部被擋住；鍵盤升起時捲動區更矮，
/// 預覽整個被捲出畫面（2026-12-19 手機實測）。所以改成由捲動區告訴預覽「你最高這麼高」。
class PreviewSpace extends InheritedWidget {
  const PreviewSpace({
    super.key,
    required this.maxHeight,
    required super.child,
  });

  final double maxHeight;

  /// 沒有外面的捲動區（例：單獨測預覽）回傳 null，由預覽自己決定。
  static double? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PreviewSpace>()?.maxHeight;

  @override
  bool updateShouldNotify(PreviewSpace oldWidget) =>
      maxHeight != oldWidget.maxHeight;
}

/// 預覽框最高佔整頁可用高度（扣掉標題列、系統列）的幾成。
///
/// 不能拿「捲動區現在剩多高」算：選取文字（多一排按鈕）、時間戳軌或文字軌出現、
/// 樣式面板打開，下面的高度都會變，預覽就會一直跳。固定比例只跟鍵盤、轉向有關。
/// 數字是照最擠的狀態（選取文字＋時間戳軌＋文字軌）在 384×853 手機量出來的，
/// 由 `test/ui/portrait_preview_test.dart` 守住。
const previewShare = 0.34;

/// 樣式面板開著時：面板（約 190 高）把捲動區擠得更矮，預覽只好更小。
/// 面板開關時預覽大小會變一次，編輯中不會再跳。
/// （其他剪輯按鈕在編輯中是灰的、仍留在畫面上，是已決定的行為，測試守著，所以不收起來換空間。）
const previewSharePanel = 0.2;

/// 預覽框再小也不小於這個高度（再小就看不到東西了）。
const previewMinHeight = 48.0;

/// 打字視窗（蓋在頁面下緣、貼著鍵盤）佔的高度，預覽要避開它。
/// 視窗高度跟輸入的行數有關，這裡抓單行到兩行的大約高度。
const editSheetReserve = 150.0;
