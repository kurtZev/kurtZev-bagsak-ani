import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'config/supabase_config.dart';
import 'localization/l10n.dart';

import 'screens/auth/login_screen.dart';
import 'screens/auth/post_auth_navigation.dart';
import 'screens/auth/reset_password_screen.dart';
import 'screens/home/splash_screen.dart';
import 'services/auth_provider.dart';
import 'services/read_aloud/read_aloud_service.dart';
import 'services/cart_service.dart';
import 'services/connectivity_service.dart';
import 'services/notification_service.dart';
import 'services/supabase_auth_service.dart';
import 'theme/app_colors.dart';
import 'theme/app_theme.dart';
import 'theme/theme_controller.dart';
import 'widgets/app_snackbar.dart';
import 'widgets/offline_banner.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Web: follows the browser's online/offline state. No-op on Android.
  connectivityService.start();

  // Sign-in (Supabase). Never blocks or breaks the start: offline, or in a
  // build without the key, the app opens and sign-in says it is not ready.
  if (SupabaseConfig.isConfigured) {
    try {
      await Supabase.initialize(
        url: SupabaseConfig.url,
        publishableKey: SupabaseConfig.anonKey,
      ).timeout(const Duration(seconds: 8));
      SupabaseAuthService.initialized = true;
      authProvider.startListening();
    } catch (e) {
      debugPrint('[main] Supabase unavailable: ${e.runtimeType}');
    }
  }

  await themeController.load();
  // The saved language is read before the first frame so the app never
  // flashes English before switching.
  await localeController.load();
  // Read-aloud settings and the recorded-clip list; never blocks the start.
  unawaited(readAloud.load());
  // Lets "System default" follow the phone's light/dark setting live.
  WidgetsBinding.instance.addObserver(themeController);
  // Phone push is off for now (see NotificationService.initialize).
  unawaited(notificationService.initialize());

  runApp(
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
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  @override
  void initState() {
    super.initState();
    themeController.addListener(_onThemeChanged);
    localeController.addListener(_onThemeChanged);
    localeController.addListener(_onLanguageChanged);
    authProvider.onSessionEnded = _openLogin;
    authProvider.onExternalSignIn = _afterExternalSignIn;
    authProvider.onPasswordRecovery = _openSetNewPassword;
    authProvider.onPasswordChangeRequired = _openChooseOwnPassword;
  }

  /// The server says this account must first choose its own password (it
  /// signed in with a temporary one): open that screen over everything.
  void _openChooseOwnPassword() {
    final navigator = notificationService.navigatorKey.currentState;
    if (navigator != null) openChooseOwnPassword(navigator);
  }

  /// Google came back, or an email link was opened, while the app was
  /// running: open the home, "finish your profile", or say what went wrong.
  void _afterExternalSignIn(String? error) {
    final navigator = notificationService.navigatorKey.currentState;
    if (navigator == null) return;
    if (error != null) {
      final context = navigator.context;
      ScaffoldMessenger.maybeOf(context)?.showAppSnackBar(
        SnackBar(content: Text(error), backgroundColor: AppColors.error),
      );
      return;
    }
    openAfterSignIn(navigator, authProvider);
  }

  /// The password reset link was opened while the app was running.
  void _openSetNewPassword() {
    notificationService.navigatorKey.currentState?.push(ResetPasswordScreen.route());
  }

  /// The session ended elsewhere (e.g. a password reset): back to login.
  void _openLogin() {
    notificationService.navigatorKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  @override
  void dispose() {
    themeController.removeListener(_onThemeChanged);
    localeController.removeListener(_onThemeChanged);
    localeController.removeListener(_onLanguageChanged);
    if (authProvider.onSessionEnded == _openLogin) authProvider.onSessionEnded = null;
    if (authProvider.onExternalSignIn == _afterExternalSignIn) authProvider.onExternalSignIn = null;
    if (authProvider.onPasswordRecovery == _openSetNewPassword) authProvider.onPasswordRecovery = null;
    if (authProvider.onPasswordChangeRequired == _openChooseOwnPassword) {
      authProvider.onPasswordChangeRequired = null;
    }
    super.dispose();
  }

  /// Notifications are written by the server, so it needs the new language
  /// too. Signed-out users send it at their next sign-in.
  void _onLanguageChanged() {
    if (authProvider.isLoggedIn) notificationService.syncLanguage();
  }

  /// Screens read [AppColors] and `l10n` directly, so a theme or language
  /// switch must rebuild every element (including routes further down the
  /// stack), not just the ones that depend on [Theme] or [Localizations].
  /// Navigation, the cart and the signed-in session are untouched.
  void _onThemeChanged() {
    setState(() {});
    void markDirty(Element element) {
      element.markNeedsBuild();
      element.visitChildren(markDirty);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(markDirty);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: notificationService.navigatorKey,
      title: 'BagsakAni',
      debugShowCheckedModeBanner: false,

      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeController.themeMode,
      themeAnimationDuration: Duration.zero,

      locale: localeController.locale,
      supportedLocales: AppLocalization.supportedLocales,
      localizationsDelegates: AppLocalization.delegates,

      builder: (context, child) => AppTheme.comfortText(
        context,
        // Web only: a bar shown while offline. Android gets child unchanged.
        OfflineBanner(
          child: AppToastHost(child: child ?? const SizedBox.shrink()),
        ),
      ),

      home: const SplashScreen(),
    );
  }
}
