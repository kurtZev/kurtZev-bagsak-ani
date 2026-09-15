import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';

import 'screens/home/splash_screen.dart';
import 'services/auth_provider.dart';
import 'services/cart_service.dart';
import 'services/notification_service.dart';
import 'theme/app_theme.dart';
import 'widgets/app_snackbar.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  await notificationService.initialize();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
        ChangeNotifierProvider<CartService>.value(value: cartService),
        ChangeNotifierProvider<NotificationService>.value(value: notificationService),
      ],
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  static const Color primaryColor = AppTheme.primary;
  static const Color secondaryColor = AppTheme.secondary;
  static const Color lightGreen = AppTheme.lightGreen;
  static const Color veryLight = AppTheme.veryLight;
  static const Color textColor = AppTheme.text;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: notificationService.navigatorKey,
      title: 'BagsakAni',
      debugShowCheckedModeBanner: false,

      theme: AppTheme.light(),

      builder: (context, child) => AppTheme.comfortText(
        context,
        AppToastHost(child: child ?? const SizedBox.shrink()),
      ),

      home: const SplashScreen(),
    );
  }
}
