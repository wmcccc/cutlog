import 'package:app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('打開 app，畫面看得到 cutlog', (tester) async {
    await tester.pumpWidget(const MainApp());

    expect(find.text('cutlog'), findsOneWidget);
  });
}
