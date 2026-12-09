import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/main.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/theme_controller.dart';
import 'package:bagsak_ani/localization/locale_provider.dart';

void main() {
  testWidgets('BagSakAni app boots up smoke test', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    // main() puts these providers above MyApp; the test must do the same.
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
          ChangeNotifierProvider<CartService>.value(value: cartService),
          ChangeNotifierProvider<NotificationService>.value(value: notificationService),
          ChangeNotifierProvider<ThemeController>.value(value: themeController),
          ChangeNotifierProvider<LocaleController>.value(value: localeController),
        ],
        child: const MyApp(),
      ),
    );
    expect(find.byType(MyApp), findsOneWidget);
    // Let the splash timers run out so nothing is left pending.
    await tester.pump(const Duration(seconds: 10));
  });
}
