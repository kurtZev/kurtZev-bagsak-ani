import 'package:bagsak_ani/screens/seller/subscription_screen.dart';
import 'package:bagsak_ani/services/subscription_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'responsive_overflow_test.dart' show installFakeImageHttp;
import 'subscription_service_test.dart' show activeState, backendState;

/// The subscription page shows exactly what the backend reports — a submitted
/// request is "Pending Approval", never "Pro Active".
void main() {
  installFakeImageHttp();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() => subscriptionService.reset());

  Future<void> pumpWithState(WidgetTester tester, Map<String, dynamic> state) async {
    tester.view.physicalSize = const Size(1400, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    subscriptionService.applyBackendState(state);
    await tester.pumpWidget(const MaterialApp(home: SubscriptionScreen()));
    await tester.pump();
    // The screen's own refresh has no backend here; re-apply the state it
    // would have received.
    subscriptionService.applyBackendState(state);
    await tester.pump();
  }

  testWidgets('free user sees subscribe buttons and no status banner', (tester) async {
    await pumpWithState(tester, backendState());

    expect(find.text('Subscribe to Pro'), findsOneWidget);
    expect(find.text('Subscribe to Premium'), findsOneWidget);
    expect(find.text('Pending Approval'), findsNothing);
    expect(find.text('Pro Active'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pending Pro shows Pending Approval, not Pro Active', (tester) async {
    await pumpWithState(
      tester,
      backendState(status: 'PENDING', plan: 'pro', pendingPlan: 'pro'),
    );

    expect(find.text('Pending Approval'), findsNWidgets(2)); // banner + card
    expect(
      find.text('Your subscription is awaiting admin approval.'),
      findsOneWidget,
    );
    expect(find.text('Pro Active'), findsNothing);
    expect(find.text('Subscribe to Pro'), findsNothing);
    expect(find.text('Subscribe to Premium'), findsOneWidget);
    // Still on Free.
    expect(find.text('Current Plan'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('approved Pro shows Pro Active', (tester) async {
    await pumpWithState(tester, activeState('pro'));

    expect(find.text('Pro Active'), findsNWidgets(2)); // banner + card
    expect(find.text('Pending Approval'), findsNothing);
    expect(find.text('Current Plan'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('approved Premium shows Premium Active', (tester) async {
    await pumpWithState(tester, activeState('premium'));

    expect(find.text('Premium Active'), findsNWidgets(2));
    expect(find.text('Pro Active'), findsNothing);
    // The banner lists what the approved plan unlocks.
    expect(find.text('✓ AI freshness: 100 photos this term'), findsOneWidget);
    expect(find.text('✓ Up to 100 active products'), findsOneWidget);
    // Server-counted usage is shown.
    expect(find.text('0 / 100'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rejected request shows the reason', (tester) async {
    await pumpWithState(
      tester,
      backendState(status: 'REJECTED', plan: 'pro', rejectionReason: 'Payment not received.'),
    );

    expect(find.text('Subscription Rejected'), findsOneWidget);
    expect(find.text('Reason: Payment not received.'), findsOneWidget);
    expect(find.text('Subscribe to Pro'), findsOneWidget);
    expect(find.text('Pro Active'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('expired plan shows Subscription Expired', (tester) async {
    await pumpWithState(tester, backendState(status: 'EXPIRED', plan: 'premium'));

    expect(find.text('Subscription Expired'), findsOneWidget);
    expect(find.text('Premium Active'), findsNothing);
    expect(find.text('Subscribe to Premium'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('active Pro with a pending Premium upgrade shows both', (tester) async {
    await pumpWithState(tester, activeState('pro', pendingPlan: 'premium'));

    expect(find.text('Pro Active'), findsNWidgets(2));
    expect(find.text('Pending Approval'), findsOneWidget); // Premium card
    expect(find.text('Your Premium request is waiting for admin approval.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

testWidgets('trial shows the trial banner and server usage, not a paid plan', (tester) async {
    await pumpWithState(
      tester,
      backendState(status: 'TRIAL', plan: 'trial', effectivePlan: 'trial', trialStatus: 'ACTIVE', productsUsed: 7),
    );

    expect(find.text('Free Trial Active'), findsOneWidget);
    expect(find.text('FREE TRIAL'), findsOneWidget);
    expect(find.text('7 / 10'), findsOneWidget);
    expect(find.text('Pro Active'), findsNothing);
    expect(find.text('Upgrade to Pro'), findsWidgets); // locked Pro features listed
    expect(tester.takeException(), isNull);
  });
}