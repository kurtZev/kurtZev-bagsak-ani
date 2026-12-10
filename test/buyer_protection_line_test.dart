import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/widgets/buyer_protection_line.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget child) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalization.supportedLocales,
      localizationsDelegates: AppLocalization.delegates,
      home: Scaffold(body: child),
    );

void main() {
  testWidgets('says only what is true for the order', (tester) async {
    await tester.pumpWidget(_app(const BuyerProtectionLine(paymentCode: 'ONLINE', isDelivery: true, paid: true)));
    await tester.pumpAndSettle();
    expect(
      find.text('Paid through BagsakAni: your money is held until you receive the goods. '
          'A photo at hand-over.'),
      findsOneWidget,
    );
    // Not paid yet (checkout, waiting for payment): what happens once she pays,
    // never that her money is already held.
    await tester.pumpWidget(_app(const BuyerProtectionLine(paymentCode: 'ONLINE', isDelivery: true)));
    await tester.pumpAndSettle();
    expect(
      find.text('Once you pay through BagsakAni, your money is held until you receive the goods. '
          'A photo at hand-over.'),
      findsOneWidget,
    );
    // Cash on delivery: the money is not held, so that is not claimed.
    await tester.pumpWidget(_app(const BuyerProtectionLine(paymentCode: 'COD', isDelivery: true)));
    await tester.pumpAndSettle();
    expect(find.text('A photo at hand-over.'), findsOneWidget);
    expect(find.textContaining('held'), findsNothing);
    // Cash meet-up: nothing to claim.
    await tester.pumpWidget(_app(const BuyerProtectionLine(paymentCode: 'COD', isDelivery: false)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('buyer-protection')), findsNothing);
  });
}
