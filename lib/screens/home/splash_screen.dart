import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../auth/login_screen.dart';
import 'home_screen.dart';
import '../seller/seller_dashboard_screen.dart';
import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../widgets/motion.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  bool _isChecking = true;

  @override
  void initState() {
    super.initState();
    _checkSessionAndNavigate();
  }

  Future<void> _checkSessionAndNavigate() async {
    // Brief splash delay
    await Future.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;

    final auth = context.read<AuthProvider>();
    final isValid = await auth.initSession();

    if (!mounted) return;

    if (isValid && auth.isLoggedIn) {
      if (auth.isSellerMode && auth.isSeller) {
        Navigator.of(context).pushReplacement(
          FadeScalePageRoute(builder: (_) => const SellerDashboardScreen()),
        );
      } else {
        Navigator.of(context).pushReplacement(
          FadeScalePageRoute(builder: (_) => const HomeScreen()),
        );
      }
    } else {
      setState(() {
        _isChecking = false;
      });
    }
  }

  void _onGetStarted() {
    final auth = context.read<AuthProvider>();
    if (auth.isLoggedIn) {
      if (auth.isSellerMode && auth.isSeller) {
        Navigator.of(context).pushReplacement(
          FadeScalePageRoute(builder: (_) => const SellerDashboardScreen()),
        );
      } else {
        Navigator.of(context).pushReplacement(
          FadeScalePageRoute(builder: (_) => const HomeScreen()),
        );
      }
    } else {
      Navigator.of(context).pushReplacement(
        FadeScalePageRoute(builder: (_) => const LoginScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return Stack(
              children: [
                // Main content
                Positioned.fill(
                  child: Column(
                    children: [
                      const Spacer(flex: 30),

                      // Logo
                      Image.asset(
                        'assets/images/logo.png',
                        width: 145,
                        height: 145,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) {
                          return SizedBox(
                            width: 145,
                            height: 145,
                            child: Icon(
                              Icons.eco_outlined,
                              size: 90,
                              color: AppColors.primaryGreen,
                            ),
                          );
                        },
                      ),

                      const SizedBox(height: 4),

                      // App name
                      Text(
                        'BagsakAni',
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryGreen,
                          height: 1.0,
                          letterSpacing: -0.7,
                        ),
                      ),

                      const SizedBox(height: 158),

                      // Get started button or loading indicator
                      SizedBox(
                        width: 236,
                        height: 49,
                        child: _isChecking
                            ? Center(
                                child: CircularProgressIndicator(
                                  valueColor: AlwaysStoppedAnimation<Color>(AppColors.primaryGreen),
                                  strokeWidth: 2.5,
                                ),
                              )
                            : ElevatedButton(
                                onPressed: _onGetStarted,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.primaryGreen,
                                  foregroundColor: AppColors.onPrimary,
                                  elevation: 0,
                                  padding: EdgeInsets.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(15),
                                  ),
                                ),
                                child: const Text(
                                  'Get started',
                                  style: TextStyle(
                                    fontSize: 23,
                                    fontWeight: FontWeight.w400,
                                    height: 1,
                                  ),
                                ),
                              ),
                      ),

                      const Spacer(flex: 18),
                    ],
                  ),
                ),

                // Bottom illustration
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: SizedBox(
                      height: 180,
                      child: CustomPaint(
                        painter: _LandscapePainter(dark: AppColors.isDark),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The splash landscape. Light mode keeps the original illustration colors;
/// dark mode draws the same shapes with BagsakAni palette tokens so the art
/// sits on the dark background like the rest of the app.
class _LandscapePainter extends CustomPainter {
  _LandscapePainter({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    // Colors
    final lightGreen = dark ? AppColors.elevatedSurface : const Color(0xFFD1E9A8);
    final lightGreen2 = dark ? AppColors.border : const Color(0xFFB9D987);
    final mediumGreen = dark ? AppColors.primaryGreen : const Color(0xFF91C568);
    final mediumGreen2 = dark ? AppColors.brightAccent : const Color(0xFF75AD52);
    final darkGreen = dark ? AppColors.lightAccent : const Color(0xFF4F943D);
    final leftLeafColor = dark ? AppColors.brightAccent : const Color(0xFF9FCB6B);
    final veinColor = dark ? AppColors.lightAccent : const Color(0xFFD7EBAF);
    final rightLeafColor = dark ? AppColors.brightAccent : const Color(0xFFA8CF72);
    final smallLeafColor = dark ? AppColors.primaryGreen : const Color(0xFF6EAA4F);

    // BACKGROUND HILL
    final backHill = Path()
      ..moveTo(0, size.height)
      ..lineTo(0, size.height * 0.45)
      ..cubicTo(
        size.width * 0.18,
        size.height * 0.42,
        size.width * 0.32,
        size.height * 0.62,
        size.width * 0.48,
        size.height * 0.60,
      )
      ..cubicTo(
        size.width * 0.65,
        size.height * 0.57,
        size.width * 0.78,
        size.height * 0.42,
        size.width,
        size.height * 0.45,
      )
      ..lineTo(size.width, size.height)
      ..close();

    canvas.drawPath(backHill, Paint()..color = lightGreen);

    // SECOND HILL
    final secondHill = Path()
      ..moveTo(0, size.height)
      ..lineTo(0, size.height * 0.59)
      ..cubicTo(
        size.width * 0.17,
        size.height * 0.54,
        size.width * 0.31,
        size.height * 0.77,
        size.width * 0.47,
        size.height * 0.70,
      )
      ..cubicTo(
        size.width * 0.62,
        size.height * 0.63,
        size.width * 0.78,
        size.height * 0.56,
        size.width,
        size.height * 0.65,
      )
      ..lineTo(size.width, size.height)
      ..close();

    canvas.drawPath(secondHill, Paint()..color = lightGreen2);

    // MEDIUM FRONT HILL
    final frontHill = Path()
      ..moveTo(0, size.height)
      ..lineTo(0, size.height * 0.69)
      ..cubicTo(
        size.width * 0.18,
        size.height * 0.62,
        size.width * 0.34,
        size.height * 0.82,
        size.width * 0.51,
        size.height * 0.78,
      )
      ..cubicTo(
        size.width * 0.67,
        size.height * 0.74,
        size.width * 0.83,
        size.height * 0.61,
        size.width,
        size.height * 0.70,
      )
      ..lineTo(size.width, size.height)
      ..close();

    canvas.drawPath(frontHill, Paint()..color = mediumGreen);

    // LOWEST DARKER HILL
    final lowestHill = Path()
      ..moveTo(0, size.height)
      ..lineTo(0, size.height * 0.82)
      ..cubicTo(
        size.width * 0.17,
        size.height * 0.72,
        size.width * 0.34,
        size.height * 0.88,
        size.width * 0.51,
        size.height * 0.84,
      )
      ..cubicTo(
        size.width * 0.68,
        size.height * 0.80,
        size.width * 0.83,
        size.height * 0.72,
        size.width,
        size.height * 0.77,
      )
      ..lineTo(size.width, size.height)
      ..close();

    canvas.drawPath(lowestHill, Paint()..color = mediumGreen2);

    // PLANT STEM
    final stemPaint = Paint()
      ..color = darkGreen
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final stem = Path()
      ..moveTo(size.width * 0.915, size.height)
      ..cubicTo(
        size.width * 0.914,
        size.height * 0.78,
        size.width * 0.905,
        size.height * 0.53,
        size.width * 0.93,
        size.height * 0.30,
      );

    canvas.drawPath(stem, stemPaint);

    // LEFT LOWER LEAF
    final leftLeaf = Path()
      ..moveTo(size.width * 0.91, size.height * 0.61)
      ..cubicTo(
        size.width * 0.81,
        size.height * 0.59,
        size.width * 0.73,
        size.height * 0.49,
        size.width * 0.72,
        size.height * 0.37,
      )
      ..cubicTo(
        size.width * 0.83,
        size.height * 0.39,
        size.width * 0.91,
        size.height * 0.47,
        size.width * 0.91,
        size.height * 0.61,
      )
      ..close();

    canvas.drawPath(leftLeaf, Paint()..color = leftLeafColor);

    // Leaf vein
    final leafVeinPaint = Paint()
      ..color = veinColor
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(
      Offset(size.width * 0.735, size.height * 0.39),
      Offset(size.width * 0.90, size.height * 0.58),
      leafVeinPaint,
    );

    // UPPER RIGHT LEAF
    final rightLeaf = Path()
      ..moveTo(size.width * 0.92, size.height * 0.43)
      ..cubicTo(
        size.width * 0.92,
        size.height * 0.28,
        size.width * 0.98,
        size.height * 0.19,
        size.width,
        size.height * 0.14,
      )
      ..lineTo(size.width, size.height * 0.47)
      ..cubicTo(
        size.width * 0.97,
        size.height * 0.43,
        size.width * 0.95,
        size.height * 0.41,
        size.width * 0.92,
        size.height * 0.43,
      )
      ..close();

    canvas.drawPath(rightLeaf, Paint()..color = rightLeafColor);

    // Upper leaf vein
    canvas.drawLine(
      Offset(size.width * 0.93, size.height * 0.41),
      Offset(size.width * 0.99, size.height * 0.21),
      leafVeinPaint,
    );

    // SMALL RIGHT LEAF
    final smallLeaf = Path()
      ..moveTo(size.width * 0.92, size.height * 0.54)
      ..cubicTo(
        size.width * 0.96,
        size.height * 0.46,
        size.width,
        size.height * 0.42,
        size.width,
        size.height * 0.42,
      )
      ..lineTo(size.width, size.height * 0.61)
      ..cubicTo(
        size.width * 0.97,
        size.height * 0.57,
        size.width * 0.95,
        size.height * 0.54,
        size.width * 0.92,
        size.height * 0.54,
      )
      ..close();

    canvas.drawPath(smallLeaf, Paint()..color = smallLeafColor);
  }

  @override
  bool shouldRepaint(covariant _LandscapePainter oldDelegate) {
    return oldDelegate.dark != dark;
  }
}
