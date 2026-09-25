import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:bagsak_ani/theme/theme_controller.dart';
import 'package:bagsak_ani/widgets/dark_mode_toggle.dart';

import 'responsive_overflow_test.dart'
    show installFakeImageHttp, kLongProfile, pumpAtWidth;
import 'responsive_screens_test.dart' show screens;

/// Files allowed to hold raw color values, and why.
const Map<String, String> kRawColorAllowlist = {
  'lib/theme/app_colors.dart': 'the palette itself',
  'lib/theme/app_theme.dart': 'Colors.transparent tints only',
  'lib/screens/home/splash_screen.dart': 'original light-mode splash artwork',
  'lib/screens/chekout/payment_method_screen.dart': 'GCash brand mark blue',
  'lib/widgets/product_image_gallery_viewer.dart': 'full-screen photo viewer',
  'lib/screens/chat/chat_with_seller_screen.dart': 'full-screen photo viewer',
};

void main() {
  installFakeImageHttp();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await themeController.setDark(false);
    authProvider.debugSeedUserData(kLongProfile, mode: 'seller');
  });

  tearDown(() => themeController.setDark(false));

  test('dark palette uses the exact BagsakAni Dark Mode values', () {
    const p = AppPalette.dark;
    expect(p.primaryBackground, const Color(0xFF0D1712));
    expect(p.surface, const Color(0xFF14221A));
    expect(p.elevatedSurface, const Color(0xFF1B2D22));
    expect(p.primaryGreen, const Color(0xFF3FA65A));
    expect(p.brightAccent, const Color(0xFF6BCB77));
    expect(p.lightAccent, const Color(0xFFA8DBB5));
    expect(p.primaryText, const Color(0xFFF3F7F4));
    expect(p.secondaryText, const Color(0xFFAAB9AE));
    expect(p.border, const Color(0xFF293A30));
    expect(p.inputBackground, const Color(0xFF1A2A20));
    expect(p.success, const Color(0xFF58C878));
    expect(p.warning, const Color(0xFFE8C65A));
    expect(p.error, const Color(0xFFE57373));
    expect(p.onPrimary, p.primaryText);
  });

  test('dark ThemeData is built from the same tokens', () {
    final t = AppTheme.dark();
    expect(t.brightness, Brightness.dark);
    expect(t.scaffoldBackgroundColor, AppPalette.dark.primaryBackground);
    expect(t.colorScheme.primary, AppPalette.dark.primaryGreen);
    expect(t.colorScheme.surface, AppPalette.dark.surface);
    expect(t.colorScheme.error, AppPalette.dark.error);
    expect(t.inputDecorationTheme.fillColor, AppPalette.dark.inputBackground);
    expect(t.dividerTheme.color, AppPalette.dark.border);
  });

  test('switching modes swaps every token and remembers the choice', () async {
    expect(AppColors.primaryBackground, AppPalette.light.primaryBackground);

    await themeController.setDark(true);
    expect(themeController.themeMode, ThemeMode.dark);
    expect(AppColors.primaryBackground, const Color(0xFF0D1712));
    expect(AppColors.primaryGreen, const Color(0xFF3FA65A));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('dark_mode_enabled'), isTrue);

    final restored = ThemeController();
    await restored.load();
    expect(restored.isDark, isTrue);
  });

  testWidgets('the Dark Mode switch flips the whole app palette',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: const DarkModeToggle(framed: true))),
    );
    expect(themeController.isDark, isFalse);

    await tester.tap(find.byType(Switch));
    await tester.pump();

    expect(themeController.isDark, isTrue);
    final label = tester.widget<Text>(find.text('Dark Mode'));
    expect(label.style?.color, AppPalette.dark.primaryText);
  });

  group('Every screen renders in Dark Mode', () {
    for (final entry in screens().entries) {
      testWidgets(entry.key, (tester) async {
        await themeController.setDark(true);
        await pumpAtWidth(tester, _darkHost(entry.value()), width: 390);
        expect(tester.takeException(), isNull);
        // Some screens (e.g. Categories) are tabs hosted by Home's Scaffold.
        if (find.byType(Scaffold).evaluate().isEmpty) return;
        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
        expect(
          scaffold.backgroundColor ?? AppPalette.dark.primaryBackground,
          AppPalette.dark.primaryBackground,
          reason: '${entry.key} must sit on the dark primary background',
        );
      });
    }
  });

  test('no screen hardcodes a color outside the BagsakAni palette', () {
    final raw = RegExp(
      r'Color\(0x|(?<![A-Za-z])Colors\.(?!transparent\b)[a-z]|Color\.from(ARGB|RGBO)',
    );
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (kRawColorAllowlist.containsKey(path)) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (raw.hasMatch(lines[i])) offenders.add('$path:${i + 1}');
      }
    }
    expect(offenders, isEmpty,
        reason: 'Use an AppColors token instead of a raw color');
  });
}

Widget _darkHost(Widget child) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
      ChangeNotifierProvider<CartService>.value(value: cartService),
      ChangeNotifierProvider<NotificationService>.value(value: notificationService),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.dark,
      builder: (context, app) =>
          AppTheme.comfortText(context, app ?? const SizedBox.shrink()),
      home: child,
    ),
  );
}
