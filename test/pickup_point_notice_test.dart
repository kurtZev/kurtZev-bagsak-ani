import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/widgets/pickup_point_notice.dart';

import 'responsive_overflow_test.dart' show hostApp, installFakeImageHttp, kTestWidths, pumpAtWidth;

/// Owner 2026-12-10: existing farmers are told once that the pin is now the
/// public pickup point, so anyone who pinned the house can move it.
void main() {
  installFakeImageHttp();

  Widget host() => hostApp(const Scaffold(body: SingleChildScrollView(child: PickupPointNotice())));

  testWidgets('shows once, until closed', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pumpAtWidth(tester, host(), width: 412);
    await tester.pump();
    expect(find.byKey(const ValueKey('pickup-point-notice')), findsOneWidget);
    expect(find.textContaining('buyers see this pin'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pickup-point-notice-close')));
    await tester.pump();
    expect(find.byKey(const ValueKey('pickup-point-notice')), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(PickupPointNotice.seenKey), isTrue);

    await tester.pumpWidget(const SizedBox());
    await pumpAtWidth(tester, host(), width: 412);
    await tester.pump();
    expect(find.byKey(const ValueKey('pickup-point-notice')), findsNothing, reason: 'only once');
  });

  testWidgets('fits every width', (tester) async {
    for (final width in kTestWidths) {
      SharedPreferences.setMockInitialValues({});
      await pumpAtWidth(tester, host(), width: width);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '$width');
    }
  });
}
