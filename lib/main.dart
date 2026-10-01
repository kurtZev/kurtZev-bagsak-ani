import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';

import 'screens/auth/login_screen.dart';
import 'screens/home/splash_screen.dart';
import 'services/ads_service.dart';
import 'services/auth_provider.dart';
import 'services/cart_service.dart';
import 'services/notification_service.dart';
import 'theme/app_theme.dart';
import 'theme/theme_controller.dart';
import 'widgets/app_snackbar.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  await themeController.load();
  // Lets "System default" follow the phone's light/dark setting live.
  WidgetsBinding.instance.addObserver(themeController);
  await notificationService.initialize();
  await adsService.initialize();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
        ChangeNotifierProvider<CartService>.value(value: cartService),
        ChangeNotifierProvider<NotificationService>.value(value: notificationService),
        ChangeNotifierProvider<ThemeController>.value(value: themeController),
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
    authProvider.onSessionEnded = _openLogin;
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
    if (authProvider.onSessionEnded == _openLogin) authProvider.onSessionEnded = null;
    super.dispose();
  }

  /// Screens read [AppColors] directly, so a mode switch must rebuild every
  /// element (including routes further down the stack), not just the ones
  /// that depend on [Theme].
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

      builder: (context, child) => AppTheme.comfortText(
        context,
        AppToastHost(child: child ?? const SizedBox.shrink()),
      ),

      home: const SplashScreen(),
    );
  }
}
