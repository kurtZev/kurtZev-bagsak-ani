import 'package:flutter_test/flutter_test.dart';
import 'package:bagsak_ani/main.dart';

void main() {
  testWidgets('BagSakAni app boots up smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());
    expect(find.byType(MyApp), findsOneWidget);
  });
}
