import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/screens/auth/finish_profile_screen.dart';
import 'package:bagsak_ani/screens/simple/simple_home_screen.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:bagsak_ani/widgets/adult_terms_line.dart';

import 'responsive_overflow_test.dart' show installFakeImageHttp, kTestWidths, pumpAtWidth;

/// A Google account that came without a name: only the name is asked.
class _NameOnlyAuth extends AuthProvider {
  final List<String> names = [];

  @override
  Future<void> completeProfile({required String name}) async {
    names.add(name);
    debugSeedUserData({
      'id': 9,
      'name': name,
      'email': 'pedro@gmail.com',
      'role': AccountRole.buyer,
      'is_seller': false,
      'has_seller_profile': false,
      'seller_status': 'NONE',
    });
  }
}

Widget _app(AuthProvider auth) => MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<CartService>.value(value: cartService),
        ChangeNotifierProvider<NotificationService>.value(value: notificationService),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (context, app) => AppTheme.comfortText(context, app ?? const SizedBox.shrink()),
        home: const FinishProfileScreen(),
      ),
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

void main() {
  installFakeImageHttp();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('asks only for the name, with the 18+ line', (tester) async {
    await pumpAtWidth(tester, _app(_NameOnlyAuth()), width: 390);
    expect(find.byType(TextFormField), findsOneWidget);
    expect(find.byType(AdultTermsLine), findsOneWidget);
    expect(find.text('Buyer'), findsNothing);
    expect(find.text('Seller'), findsNothing);
    expect(find.textContaining('birth'), findsNothing);
  });

  testWidgets('saving the name opens the one home as a buyer', (tester) async {
    final auth = _NameOnlyAuth();
    await pumpAtWidth(tester, _app(auth), width: 390);
    await tester.enterText(find.byKey(const ValueKey('finish-profile-name')), 'Pedro Santos');
    final save = find.byKey(const ValueKey('finish_profile_save'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await _settle(tester);
    expect(auth.names, ['Pedro Santos']);
    expect(find.byType(SimpleHomeScreen), findsOneWidget);
  });

  testWidgets('fits every phone and tablet width', (tester) async {
    for (final width in kTestWidths) {
      await pumpAtWidth(tester, _app(_NameOnlyAuth()), width: width);
      expect(tester.takeException(), isNull, reason: 'overflow at $width');
    }
  });
}
