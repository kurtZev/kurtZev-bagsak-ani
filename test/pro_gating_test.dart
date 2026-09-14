import 'package:bagsak_ani/screens/stores/nearby_stores_screen.dart';
import 'package:bagsak_ani/services/subscription_service.dart';
import 'package:bagsak_ani/widgets/pro_feature_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'responsive_overflow_test.dart' show installFakeImageHttp;
import 'subscription_service_test.dart'
    show FakeSubscriptionApi, activeState, backendState;

/// A stand-in for the real service so the gate can be driven through every
/// plan state without touching SharedPreferences or the network.
class _FakeSubscription extends ChangeNotifier {
  bool isPro;

  _FakeSubscription({this.isPro = false});

  void setPro(bool value) {
    isPro = value;
    notifyListeners();
  }
}

/// Mirrors [ProGate]'s decision against the fake, so the branch itself is
/// exercised without depending on the singleton's cached state.
class _TestProGate extends StatelessWidget {
  final _FakeSubscription service;

  const _TestProGate({required this.service});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) => service.isPro
          ? const Scaffold(body: Center(child: Text('PRO CONTENT')))
          : ProFeatures.nearbyStoresGuard(),
    );
  }
}

void main() {
  installFakeImageHttp();

  group('SubscriptionService.isPro', () {
    late FakeSubscriptionApi api;
    late SubscriptionService service;

    setUp(() {
      api = FakeSubscriptionApi();
      service = SubscriptionService.withApi(api);
    });

    test('free plan is not Pro', () {
      expect(service.isPro, isFalse);
    });

    test('pro and premium are the Pro plans', () {
      expect(SubscriptionService.proPlanIds, {'pro', 'premium'});
    });

    test('a pending Pro request does not grant access', () async {
      api.current = backendState(status: 'PENDING', plan: 'pro', pendingPlan: 'pro');
      await service.subscribeToPlan(SubscriptionPlan.pro);

      expect(service.isPro, isFalse);
    });

    test('an approved, active Pro plan grants access', () {
      service.applyBackendState(activeState('pro'));
      expect(service.isPro, isTrue);
    });

    test('premium also grants Pro access', () {
      service.applyBackendState(activeState('premium'));
      expect(service.isPro, isTrue);
    });

    test('a rejected request does not grant access', () {
      service.applyBackendState(backendState(status: 'REJECTED', plan: 'pro'));
      expect(service.isPro, isFalse);
    });

    test('downgrading to free removes access', () async {
      service.applyBackendState(activeState('pro'));
      expect(service.isPro, isTrue);

      api.current = backendState();
      await service.subscribeToPlan(SubscriptionPlan.free);
      expect(service.isPro, isFalse);
    });

    test('cancelling removes access', () async {
      service.applyBackendState(activeState('pro'));
      api.current = backendState(status: 'CANCELLED', plan: 'pro');
      await service.cancelSubscription();

      expect(service.isPro, isFalse);
    });

    test('approval notifies listeners so gated screens rebuild', () async {
      var notifications = 0;
      void listener() => notifications++;
      service.addListener(listener);

      api.current = activeState('pro');
      await service.refreshProStatus();
      service.removeListener(listener);

      expect(notifications, greaterThan(0));
      expect(service.isPro, isTrue);
    });
  });

  group('ProFeatures copy', () {
    test('names the two gated features', () {
      expect(ProFeatures.nearbyStoresName, 'Nearby Stores');
      expect(ProFeatures.myStoreName, 'Add Your Store');
    });

    test('lists what each unlock gives the user', () {
      expect(ProFeatures.nearbyStoresBenefits, isNotEmpty);
      expect(ProFeatures.myStoreBenefits, isNotEmpty);
      expect(
        ProFeatures.nearbyStoresBenefits,
        contains('Distance from stores'),
      );
      expect(
        ProFeatures.myStoreBenefits,
        contains('Appear on the Nearby Stores map'),
      );
    });
  });

  group('ProFeatureGuard', () {
    testWidgets('explains the feature instead of hiding it', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: ProFeatures.nearbyStoresGuard()),
      );
      await tester.pump();

      expect(find.text('Nearby Stores'), findsOneWidget);
      expect(
        find.text('This feature is available with BagSakAni Pro.'),
        findsOneWidget,
      );
      expect(find.text('Upgrade to Pro'), findsOneWidget);
      expect(find.text('Maybe Later'), findsOneWidget);
    });

    testWidgets('lists the benefits of upgrading', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: ProFeatures.nearbyStoresGuard()),
      );
      await tester.pump();

      for (final benefit in ProFeatures.nearbyStoresBenefits) {
        expect(find.text(benefit), findsOneWidget);
      }
    });

    testWidgets('the seller lock names store mapping', (tester) async {
      await tester.pumpWidget(MaterialApp(home: ProFeatures.myStoreGuard()));
      await tester.pump();

      expect(find.text('Add Your Store'), findsOneWidget);
      expect(find.text('Add your store location'), findsOneWidget);
    });

    testWidgets('carries a PRO badge', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: ProFeatures.nearbyStoresGuard()),
      );
      await tester.pump();

      expect(find.byType(ProBadge), findsOneWidget);
      expect(find.text('PRO'), findsOneWidget);
    });
  });

  group('ProBadge', () {
    testWidgets('shows a padlock for locked navigation entries',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Center(child: ProBadge(showLock: true))),
        ),
      );

      expect(find.text('PRO'), findsOneWidget);
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    });

    testWidgets('omits the padlock by default', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Center(child: ProBadge())),
        ),
      );

      expect(find.byIcon(Icons.lock_outline), findsNothing);
    });
  });

  group('Pro gate routing', () {
    testWidgets('a free user lands on the upgrade screen', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: _TestProGate(service: _FakeSubscription())),
      );
      await tester.pump();

      expect(find.text('Upgrade to Pro'), findsOneWidget);
      expect(find.text('PRO CONTENT'), findsNothing);
    });

    testWidgets('a Pro user goes straight through', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: _TestProGate(service: _FakeSubscription(isPro: true)),
        ),
      );
      await tester.pump();

      expect(find.text('PRO CONTENT'), findsOneWidget);
      expect(find.text('Upgrade to Pro'), findsNothing);
    });

    testWidgets('activating a subscription unlocks without a restart',
        (tester) async {
      final service = _FakeSubscription();
      await tester.pumpWidget(
        MaterialApp(home: _TestProGate(service: service)),
      );
      await tester.pump();
      expect(find.text('Upgrade to Pro'), findsOneWidget);

      service.setPro(true);
      await tester.pump();

      expect(find.text('PRO CONTENT'), findsOneWidget);
      expect(find.text('Upgrade to Pro'), findsNothing);
    });

    testWidgets('an expiring subscription locks the feature again',
        (tester) async {
      final service = _FakeSubscription(isPro: true);
      await tester.pumpWidget(
        MaterialApp(home: _TestProGate(service: service)),
      );
      await tester.pump();
      expect(find.text('PRO CONTENT'), findsOneWidget);

      service.setPro(false);
      await tester.pump();

      expect(find.text('Upgrade to Pro'), findsOneWidget);
      expect(find.text('PRO CONTENT'), findsNothing);
    });
  });

  group('Gated screens still build', () {
    testWidgets('NearbyStoresScreen builds without a Pro plan', (tester) async {
      // It is never reached this way in the app, but it must not throw if a
      // subscription lapses while the screen is open.
      await tester.pumpWidget(const MaterialApp(home: NearbyStoresScreen()));
      await tester.pump();

      expect(tester.takeException(), isNull);
    });
  });
}
