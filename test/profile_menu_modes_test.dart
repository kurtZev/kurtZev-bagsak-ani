import 'package:bagsak_ani/config/feature_flags.dart';
import 'package:bagsak_ani/screens/profile/buyer_subscription_screen.dart';
import 'package:bagsak_ani/screens/profile/profile_screen.dart';
import 'package:bagsak_ani/screens/profile/settings_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_profile_screen.dart';
import 'package:bagsak_ani/screens/support/help_center_screen.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'responsive_overflow_test.dart'
    show hostApp, installFakeImageHttp, kLongProfile;

Future<void> _pump(WidgetTester tester, Widget screen) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(412, 2400);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(hostApp(screen));
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _open(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  // These cover the paid-plan screens, which are hidden while plans are off.
  setUpAll(() => FeatureFlags.subscriptions = true);
  tearDownAll(() => FeatureFlags.subscriptions = false);
  installFakeImageHttp();

  group('Buyer profile menu', () {
    setUp(() => authProvider.debugSeedUserData(kLongProfile, mode: 'buyer'));

    testWidgets('has Plan, Help and Settings but no My Reviews',
        (tester) async {
      await _pump(tester, const ProfileScreen());

      for (final label in ['My Addresses', 'Plan', 'Help', 'Settings', 'Log out']) {
        expect(find.text(label), findsOneWidget, reason: '$label in Buyer Mode');
      }
      expect(find.text('My Reviews'), findsNothing);
      expect(find.text('Subscription'), findsNothing);
      expect(find.text('Seller tools'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Plan opens the buyer subscription screen', (tester) async {
      await _pump(tester, const ProfileScreen());
      await _open(tester, 'Plan');
      expect(find.byType(BuyerSubscriptionScreen), findsOneWidget);
    });
  });

  group('Seller profile menu', () {
    setUp(() => authProvider.debugSeedUserData(kLongProfile, mode: 'seller'));

    testWidgets('keeps every seller action and adds My Reviews, Help, Settings',
        (tester) async {
      await _pump(tester, const SellerProfileScreen());

      for (final label in [
        'Switch to Buyer Mode',
        'Edit shop profile',
        'My Plan',
        'Seller tools',
        'My Reviews',
        'Help',
        'Settings',
        'Log out',
      ]) {
        expect(find.text(label), findsOneWidget, reason: '$label in Seller Mode');
      }
      expect(find.text('I offer delivery'), findsOneWidget);
      // The buyer's Plan row never shows in Seller Mode.
      expect(find.text('Plan'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Help and Settings open the shared screens', (tester) async {
      await _pump(tester, const SellerProfileScreen());

      await _open(tester, 'Help');
      expect(find.byType(HelpCenterScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pump(const Duration(seconds: 1));

      await _open(tester, 'Settings');
      expect(find.byType(SettingsScreen), findsOneWidget);
    });
  });
}
