import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:bagsak_ani/screens/auth/login_screen.dart';
import 'package:bagsak_ani/screens/home/home_screen.dart';
import 'package:bagsak_ani/screens/profile/language_screen.dart';
import 'package:bagsak_ani/screens/profile/policies_screen.dart';
import 'package:bagsak_ani/screens/profile/settings_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_dashboard_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_navigation.dart';
import 'package:bagsak_ani/screens/simple/simple_home_screen.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:bagsak_ani/widgets/app_back_button.dart';
import 'package:bagsak_ani/widgets/start_home_button.dart';

import 'responsive_overflow_test.dart' show hostApp, installFakeImageHttp, kLongProfile;

/// Owner 2026-12-10: "fix all the arrows, the nav". One back arrow on every
/// pushed screen, none on the root screens, and Back never leads nowhere.
Future<void> _pump(WidgetTester tester, Widget screen) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(412, 915);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(hostApp(screen));
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  installFakeImageHttp();

  setUp(() => authProvider.debugSeedUserData(kLongProfile, mode: 'buyer'));

  group('pushed screens have exactly one back arrow', () {
    for (final entry in <String, Widget Function()>{
      'Language': () => const LanguageScreen(),
      'Settings': () => const SettingsScreen(),
      'Policies': () => const PoliciesScreen(),
    }.entries) {
      testWidgets(entry.key, (tester) async {
        await _pump(
          tester,
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => entry.value())),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await _settle(tester);

        expect(find.byType(AppBackButton), findsOneWidget);
        expect(find.byType(BackButton), findsNothing, reason: 'no second, automatic arrow');
        final button = tester.getSize(find.byType(AppBackButton));
        expect(button.width, greaterThanOrEqualTo(48));
        expect(button.height, greaterThanOrEqualTo(48));

        await tester.tap(find.byType(AppBackButton));
        await _settle(tester);
        expect(find.text('open'), findsOneWidget, reason: 'Back goes back one screen');
      });
    }
  });

  testWidgets('Back on a screen opened on its own goes home, not nowhere', (tester) async {
    await _pump(tester, const LanguageScreen());
    await tester.tap(find.byType(AppBackButton));
    await _settle(tester);
    expect(find.byType(SimpleHomeScreen), findsOneWidget);
  });

  testWidgets('signed out, that Back goes to Log in', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(412, 915);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: AuthProvider()),
        ChangeNotifierProvider<CartService>.value(value: cartService),
        ChangeNotifierProvider<NotificationService>.value(value: notificationService),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: const PoliciesScreen()),
    ));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(AppBackButton));
    await _settle(tester);
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  group('root screens have no back arrow', () {
    testWidgets('the one home', (tester) async {
      await _pump(tester, const SimpleHomeScreen());
      expect(find.byType(AppBackButton), findsNothing);
      expect(find.byType(BackButton), findsNothing);
    });

    testWidgets('Buy: a Home button instead, and the bar in the seller order', (tester) async {
      await _pump(tester, const HomeScreen());
      expect(find.byType(AppBackButton), findsNothing);
      expect(find.byType(StartHomeButton), findsOneWidget);
      final x = [
        for (final label in ['Buy', 'Orders', 'Map', 'Profile'])
          tester.getCenter(find.byKey(ValueKey('buyer-nav-$label'))).dx,
      ];
      expect(x, orderedEquals([...x]..sort()), reason: 'Buy | Orders | Map | Profile');
    });

    testWidgets('My harvest: a Home button instead', (tester) async {
      authProvider.debugSeedUserData(kLongProfile, mode: 'seller');
      await _pump(tester, const SellerDashboardScreen());
      expect(find.byType(AppBackButton), findsNothing);
      expect(find.byType(StartHomeButton), findsOneWidget);
      expect(find.byKey(const ValueKey('seller-nav-My harvest')), findsOneWidget);
    });
  });

  testWidgets('the My harvest tab returns to the dashboard, not the one home under it', (tester) async {
    authProvider.debugSeedUserData(kLongProfile, mode: 'seller');
    await _pump(tester, const SimpleHomeScreen());
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.push(sellerDashboardRoute());
    await _settle(tester);
    navigator.push(MaterialPageRoute(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => openSellerTab(context, SellerNavTab.dashboard, from: SellerNavTab.orders),
          child: const Text('tab'),
        ),
      ),
    ));
    await _settle(tester);
    await tester.tap(find.text('tab'));
    await _settle(tester);
    expect(find.byType(SellerDashboardScreen), findsOneWidget);
  });
}
