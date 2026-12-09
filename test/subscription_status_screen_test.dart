import 'package:bagsak_ani/config/feature_flags.dart';
import 'package:bagsak_ani/screens/seller/subscription_screen.dart';
import 'package:bagsak_ani/services/subscription_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'responsive_overflow_test.dart' show installFakeImageHttp;
import 'subscription_service_test.dart' show activeState, backendState;

/// The subscription page shows exactly what the backend reports — a submitted
/// payment is "Waiting for Admin Verification", never "Pro Active".
void main() {
  // These cover the paid-plan screens, which are hidden while plans are off.
  setUpAll(() => FeatureFlags.subscriptions = true);
  tearDownAll(() => FeatureFlags.subscriptions = false);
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
    expect(find.text('Waiting for Verification'), findsNothing);
    expect(find.text('Payment history'), findsNothing);
    expect(find.text('Pro Active'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('submitted Pro payment waits for verification, not Pro Active', (tester) async {
    await pumpWithState(
      tester,
      backendState(status: 'PENDING', plan: 'pro', pendingPlan: 'pro'),
    );

    expect(find.text('Payment Submitted'), findsOneWidget); // banner
    expect(find.text('Your payment is waiting for admin verification.'), findsOneWidget);
    expect(find.text('Status: Pending Admin Approval'), findsOneWidget);
    expect(find.text('Waiting for Verification'), findsOneWidget); // Pro card
    expect(find.text('PENDING APPROVAL'), findsOneWidget);
    expect(find.text('Pro Active'), findsNothing);
    expect(find.text('Subscribe to Pro'), findsNothing);
    expect(find.text('Subscribe to Premium'), findsOneWidget);
    // Still on Free.
    expect(find.text('Current Plan'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('approved Pro shows Pro Active', (tester) async {
    await pumpWithState(tester, activeState('pro'));

    expect(find.text('Subscription Active'), findsOneWidget); // banner
    expect(find.text('Plan: Pro'), findsOneWidget);
    expect(find.text('Status: Active'), findsOneWidget);
    expect(find.textContaining('Valid until: '), findsOneWidget);
    expect(find.text('Pro Active'), findsOneWidget); // card
    expect(find.text('Waiting for Verification'), findsNothing);
    expect(find.text('Current Plan'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('approved Premium shows Premium Active', (tester) async {
    await pumpWithState(tester, activeState('premium'));

    expect(find.text('Subscription Active'), findsOneWidget);
    expect(find.text('Premium Active'), findsOneWidget);
    expect(find.text('Pro Active'), findsNothing);
    // The banner lists what the approved plan unlocks.
    expect(find.text('• 150 AI Freshness Scans per 3 months'), findsOneWidget);
    expect(find.text('150 / 150 scans remaining'), findsOneWidget);
    expect(find.text('• Up to 100 active products'), findsOneWidget);
    // Server-counted usage is shown.
    expect(find.text('0 / 100'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rejected payment shows the reason and a way to pay again', (tester) async {
    await pumpWithState(
      tester,
      backendState(status: 'REJECTED', plan: 'pro', rejectionReason: 'Payment not received.'),
    );

    expect(find.text('Payment Rejected'), findsOneWidget);
    expect(find.text('Plan: Pro'), findsOneWidget);
    expect(find.text('Reason: Payment not received.'), findsOneWidget);
    expect(find.text('Status: Rejected'), findsOneWidget);
    expect(find.text('Submit New Payment'), findsOneWidget);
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

    expect(find.text('Subscription Active'), findsOneWidget);
    expect(find.text('Pro Active'), findsOneWidget);
    expect(find.text('Waiting for Verification'), findsOneWidget); // Premium card
    expect(find.text('Your Premium payment is waiting for admin verification.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

testWidgets('trial shows the trial banner and server usage, not a paid plan', (tester) async {
    await pumpWithState(
      tester,
      backendState(status: 'TRIAL', plan: 'trial', effectivePlan: 'trial', trialStatus: 'ACTIVE', productsUsed: 7),
    );

    expect(find.text('Pro Trial Active'), findsOneWidget);
    expect(find.text('PRO TRIAL'), findsOneWidget);
    expect(find.text('7 / 50'), findsOneWidget);
    expect(find.text('30 / 30 scans remaining'), findsOneWidget);
    expect(find.text('Pro Active'), findsNothing);
    expect(find.text('Upgrade to Pro'), findsWidgets); // locked Pro features listed
    expect(tester.takeException(), isNull);
  });

  testWidgets('submitted payment shows plan, amount, reference and receipt', (tester) async {
    final state = backendState(status: 'PENDING', plan: 'pro', pendingPlan: 'pro');
    state['pending_request'] = {
      'id': 7, 'plan': 'pro', 'plan_name': 'Pro', 'status': 'PENDING', 'payment_status': 'PENDING',
      'price': '99.00', 'amount_paid': '99.00', 'payment_method': 'GCASH', 'payment_reference': '123456789',
      'has_receipt': true, 'submitted_at': '2026-10-01T08:00:00Z',
    };
    await pumpWithState(tester, state);

    expect(find.text('Payment Submitted'), findsOneWidget);
    expect(find.text('Plan: Pro'), findsOneWidget);
    expect(find.text('Amount: ₱99'), findsOneWidget);
    expect(find.text('GCash Reference: 123456789'), findsOneWidget);
    expect(find.text('Receipt: Uploaded'), findsOneWidget);
    expect(find.text('Status: Pending Admin Approval'), findsOneWidget);
    expect(find.text('Subscription Active'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('payment history lists every payment with its status', (tester) async {
    subscriptionService.applyPaymentHistory([
      {
        'id': 2, 'plan_id': 'pro', 'plan_name': 'Pro', 'price': '99.00', 'amount_paid': '99.00',
        'status': 'PENDING', 'payment_status': 'PENDING', 'payment_method': 'GCASH',
        'payment_reference': '1234567890123', 'submitted_at': '2026-09-29T08:00:00Z', 'has_receipt': true,
      },
      {
        'id': 1, 'plan_id': 'pro', 'plan_name': 'Pro', 'price': '99.00', 'amount_paid': '90.00',
        'status': 'REJECTED', 'payment_status': 'REJECTED', 'payment_method': 'GCASH',
        'payment_reference': '9876543210987', 'submitted_at': '2026-09-20T08:00:00Z',
        'rejection_reason': 'Amount does not match the plan price.',
      },
    ]);
    await pumpWithState(tester, backendState(status: 'PENDING', plan: 'pro', pendingPlan: 'pro'));

    expect(find.text('Payment history'), findsOneWidget);
    expect(find.text('Reference: 1234567890123'), findsOneWidget);
    expect(find.text('Submitted: Sep 29, 2026'), findsOneWidget);
    expect(find.text('Receipt: Uploaded'), findsOneWidget);
    expect(find.text('Receipt: Not provided'), findsOneWidget);
    expect(find.text('Status: Pending Verification', findRichText: true), findsOneWidget);
    expect(find.text('₱90'), findsOneWidget);
    expect(find.text('Reason: Amount does not match the plan price.'), findsOneWidget);
    expect(find.text('Pro Active'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
