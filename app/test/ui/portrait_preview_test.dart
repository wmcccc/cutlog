// 直拍影片的預覽框要整個放得進捲動區（2026-12-19）：
// 手機 384×853 實測，直拍預覽 240×427 比捲動區分到的高度高，下半部被擋住；
// 鍵盤升起時捲動區更矮，預覽整個被捲出畫面。預覽框高度要跟著捲動區實際可用的高度縮小。
import 'package:app/logic/text_item.dart';
import 'package:app/ui/text_edit_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'text_ui_helpers.dart';

const _phone = Size(384, 853);
const _portrait = Size(1080, 1920);

/// 照手機的樣子：系統狀態列在上、手勢導覽列在下，時間軸有文字軌（時間戳軌預設就有）。
const _texts = [
  TextItem(text: '一', clip: 0, from: 0, to: 6000),
  TextItem(text: '二', clip: 0, from: 6000, to: 12000, track: 1),
];

Future<void> _open(WidgetTester tester, {Size video = _portrait}) async {
  tester.view.padding = const FakeViewPadding(top: 36, bottom: 48);
  tester.view.viewPadding = const FakeViewPadding(top: 36, bottom: 48);
  addTearDown(tester.view.resetPadding);
  addTearDown(tester.view.resetViewPadding);
  await openEditor(tester, screen: _phone, videoSize: video, texts: _texts);
}

/// 預覽框所在那個捲動區（剪輯頁最外層的）可看到的範圍。
Rect _viewport(WidgetTester tester) {
  final scroll = find
      .ancestor(
        of: find.byKey(const ValueKey('sequence-canvas')),
        matching: find.byType(SingleChildScrollView),
      )
      .first;
  return tester.getRect(scroll);
}

void _expectInside(WidgetTester tester) {
  final canvas = canvasRect(tester);
  final view = _viewport(tester);
  expect(
    canvas.top,
    greaterThanOrEqualTo(view.top - 0.01),
    reason: '預覽框上緣 ${canvas.top} 在捲動區 $view 外面',
  );
  expect(
    canvas.bottom,
    lessThanOrEqualTo(view.bottom + 0.01),
    reason: '預覽框下緣 ${canvas.bottom} 在捲動區 $view 外面（要往上捲才看得到）',
  );
}

void main() {
  testWidgets('直拍影片：預覽框整個在捲動區裡，不用捲', (tester) async {
    await _open(tester);
    _expectInside(tester);
    // 比例仍是直拍 9:16
    final canvas = canvasRect(tester);
    expect(canvas.width / canvas.height, closeTo(9 / 16, 0.001));
  });

  testWidgets('選取文字：預覽框不跳動、還是整個看得到', (tester) async {
    await _open(tester);
    final before = canvasRect(tester);
    final text = containerOf(tester).read(textEditControllerProvider.notifier);

    await lineAt(tester, 100);
    text.select(0); // 下面多出一排「編輯／樣式／…」
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('text-style')), findsOneWidget);
    expect(canvasRect(tester), before, reason: '選取文字，預覽框大小和位置不能變');
    _expectInside(tester);
  });

  testWidgets('樣式面板開著：預覽框縮小到整個看得到，面板收起後回到原大小', (tester) async {
    await _open(tester);
    final before = canvasRect(tester);
    final text = containerOf(tester).read(textEditControllerProvider.notifier);
    await lineAt(tester, 100);
    text.select(0);
    await tester.pumpAndSettle();

    text.openPanel(); // 面板（約 190 高）蓋住時間軸，其他剪輯按鈕還在但停用
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('text-style-panel')), findsOneWidget);
    _expectInside(tester);
    expect(canvasRect(tester).height, lessThan(before.height));
    expect(canvasRect(tester).height, greaterThan(100), reason: '縮到看不清楚就沒意義');

    text.cancelPanel();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('text-style-panel')), findsNothing);
    expect(canvasRect(tester), before, reason: '面板收起後預覽框回到原本的大小');
  });

  testWidgets('時間戳：選取時間戳也一樣', (tester) async {
    await _open(tester);
    final before = canvasRect(tester);
    await lineAt(tester, 30);
    await containerOf(tester)
        .read(textEditControllerProvider.notifier)
        .selectStampItem();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('stamp-style')), findsOneWidget);
    expect(canvasRect(tester), before);
    _expectInside(tester);
  });

  testWidgets('直拍影片：鍵盤升起後預覽框還是整個看得到', (tester) async {
    await _open(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    _expectInside(tester);
    expect(canvasRect(tester).height, greaterThan(40), reason: '縮到看不見就沒意義');
  });

  testWidgets('樣式面板開著又打字（鍵盤升起）：預覽框不比只開面板時大', (tester) async {
    await _open(tester);
    final text = containerOf(tester).read(textEditControllerProvider.notifier);
    await lineAt(tester, 100);
    text.select(0);
    await tester.pumpAndSettle();
    text.openPanel();
    await tester.pumpAndSettle();
    final panelOnly = canvasRect(tester);

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    // 手機實測：面板還在，鍵盤一升起預覽被放大、下半截被輸入框和面板蓋住
    expect(canvasRect(tester).height, lessThanOrEqualTo(panelOnly.height));
  });

  testWidgets('橫拍影片：大小照舊（寬撐滿、16:9）', (tester) async {
    await _open(tester, video: const Size(1920, 1080));
    _expectInside(tester);
    final canvas = canvasRect(tester);
    expect(canvas.width / canvas.height, closeTo(16 / 9, 0.001));
    expect(canvas.width, closeTo(_phone.width - 32, 0.5));
  });
}
