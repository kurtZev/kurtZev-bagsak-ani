import 'package:bagsak_ani/screens/cart/cart_screen.dart';
import 'package:bagsak_ani/screens/chat/conversations_screen.dart';
import 'package:bagsak_ani/screens/home/home_screen.dart';
import 'package:bagsak_ani/screens/home/notification_screen.dart';
import 'package:bagsak_ani/screens/profile/profile_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_dashboard_screen.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'responsive_overflow_test.dart'
    show hostApp, installFakeImageHttp, kLongProfile;

const _cart = ValueKey('top-nav-cart');
const _messages = ValueKey('top-nav-messages');
const _notifications = ValueKey('top-nav-notifications');

Future<void> pumpBuyer(WidgetTester tester, Widget screen,
    {double width = 320}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(width, 690);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(hostApp(screen));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  installFakeImageHttp();

  setUp(() {
    authProvider.debugSeedUserData(kLongProfile, mode: 'buyer');
  });

  group('Buyer top navigation', () {
    testWidgets('Cart, Messages and Notifications sit at the top, once each',
        (tester) async {
      await pumpBuyer(tester, const HomeScreen());

      expect(find.byKey(_cart), findsOneWidget);
      expect(find.byKey(_messages), findsOneWidget);
      expect(find.byKey(_notifications), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('bottom navigation keeps its other items and drops Cart/Chat',
        (tester) async {
      await pumpBuyer(tester, const HomeScreen());

      for (final label in ['Home', 'Map', 'Orders', 'Profile']) {
        expect(find.byKey(ValueKey('buyer-nav-$label')), findsOneWidget,
            reason: '$label should stay in the bottom bar');
      }
      for (final label in ['Cart', 'Chat', 'Messages', 'Notifications']) {
        expect(find.byKey(ValueKey('buyer-nav-$label')), findsNothing,
            reason: '$label must not be duplicated in the bottom bar');
      }
    });

    testWidgets('each top button opens its existing screen', (tester) async {
      await pumpBuyer(tester, const HomeScreen());

      Future<void> tapAndSettle(Finder target) async {
        await tester.tap(target);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      await tapAndSettle(find.byKey(_cart));
      expect(find.byType(CartScreen), findsOneWidget);

      await tapAndSettle(find.byTooltip('Back').first);
      await tapAndSettle(find.byKey(_messages));
      expect(find.byType(ConversationsScreen), findsOneWidget);

      await tapAndSettle(find.byTooltip('Back').first);
      await tapAndSettle(find.byKey(_notifications));
      expect(find.byType(NotificationScreen), findsOneWidget);
    });

    testWidgets('the Profile tab shows the same top buttons', (tester) async {
      await pumpBuyer(tester, const ProfileScreen());

      expect(find.byKey(_cart), findsOneWidget);
      expect(find.byKey(_messages), findsOneWidget);
      expect(find.byKey(_notifications), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Seller top navigation', () {
    testWidgets('seller header keeps Messages and Notifications, never a Cart',
        (tester) async {
      authProvider.debugSeedUserData(kLongProfile, mode: 'seller');
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(412, 860);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(hostApp(const SellerDashboardScreen()));
      await tester.pump(const Duration(seconds: 1));

      expect(find.byTooltip('Messages'), findsOneWidget);
      expect(find.byTooltip('Notifications'), findsOneWidget);
      // The buyer's Cart never appears in Seller Mode.
      expect(find.byKey(_cart), findsNothing);
      expect(find.text('Cart'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
