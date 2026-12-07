import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../auth/login_screen.dart';
import '../auth/post_auth_navigation.dart';
import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../widgets/bagsakani_logo.dart';
import '../../widgets/motion.dart';
import '../../services/launch_screen/launch_screen_stub.dart'
    if (dart.library.js_interop) '../../services/launch_screen/launch_screen_web.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  static const double _logoHeight = 145;
  static const double _actionGap = 158;
  static const double _actionHeight = 49;

  bool _isChecking = true;
  bool _leaving = false;

  /// One timeline for the whole launch, in two beats. First the logo builds
  /// itself alone at the centre of the screen (its outline is drawn in, then
  /// its plant grows) and the name fades in under it. Then the pair glides
  /// up to its place while the landscape rises, the plant at the corner
  /// sprouts and the button fades in. It plays once and never loops.
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  /// Where the first beat ends. The web build starts here: its HTML launch
  /// screen (web/index.html) has already shown the logo building itself.
  static const double _secondBeat = 0.52;

  late final Animation<double> _logo = CurvedAnimation(
    parent: _intro,
    curve: const Interval(0, 0.48),
  );
  late final Animation<double> _name = CurvedAnimation(
    parent: _intro,
    curve: const Interval(0.3, 0.46, curve: AppMotion.ease),
  );
  late final Animation<double> _settle = CurvedAnimation(
    parent: _intro,
    curve: const Interval(_secondBeat, 0.78, curve: Curves.easeInOutCubic),
  );
  late final Animation<double> _landscape = CurvedAnimation(
    parent: _intro,
    curve: const Interval(_secondBeat, 1),
  );
  late final Animation<double> _action = CurvedAnimation(
    parent: _intro,
    curve: const Interval(0.76, 0.94, curve: Curves.easeOut),
  );
  bool _introStarted = false;

  @override
  void initState() {
    super.initState();
    _checkSessionAndNavigate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_introStarted) return;
    _introStarted = true;
    _startIntro();
  }

  /// Starts the launch once the logo's two layers are decoded, so the logo
  /// never shows half-loaded. On the web it also waits for the HTML launch
  /// screen to finish its own logo animation, then takes over from it.
  Future<void> _startIntro() async {
    final reduced = AppMotion.reduced(context);
    // Reduced motion: everything is simply there.
    if (reduced) {
      _intro.value = 1;
    } else if (kIsWeb) {
      _intro.value = _secondBeat;
    }
    // The login page's logo, loaded ahead so it is there the moment the
    // page opens. Not waited for: it must never hold up the launch.
    precacheImage(const AssetImage(BagsakAniLogo.assetPath), context)
        .catchError((Object _) {});
    try {
      await Future.wait([
        precacheImage(const AssetImage(AnimatedBagsakAniLogo.basePath), context),
        precacheImage(const AssetImage(AnimatedBagsakAniLogo.plantPath), context),
      ]);
    } catch (_) {
      // A missing image must never hold up the launch.
    }
    final wait = browserLaunchScreenRemaining();
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    // Always cleared, even if a signed-in user has already left this screen.
    hideBrowserLaunchScreen();
    if (!mounted) return;
    if (!reduced) _intro.forward();
  }

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  Future<void> _checkSessionAndNavigate() async {
    // The session check starts straight away; the short minimum only lets
    // the logo finish building itself when the check returns at once.
    final auth = context.read<AuthProvider>();
    final results = await Future.wait<Object?>([
      auth.initSession(),
      Future<void>.delayed(const Duration(milliseconds: 1200)),
    ]);
    final isValid = results.first as bool;

    if (!mounted) return;

    if (isValid && auth.isLoggedIn) {
      openAccountHome(Navigator.of(context), auth);
    } else {
      setState(() {
        _isChecking = false;
      });
    }
  }

  void _onGetStarted() {
    // A second tap while the screen is already leaving does nothing.
    if (_leaving) return;
    final auth = context.read<AuthProvider>();
    if (auth.isLoggedIn) {
      _leaving = true;
      openAccountHome(Navigator.of(context), auth);
    } else {
      // Navigation starts at once. This screen fades and shrinks slightly
      // underneath while the login page fades in and rises over it.
      setState(() => _leaving = true);
      Navigator.of(context).pushReplacement(
        RisePageRoute(builder: (_) => const LoginScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: AnimatedOpacity(
        opacity: _leaving ? 0 : 1,
        duration: AppMotion.reduced(context) ? Duration.zero : AppMotion.medium,
        curve: Curves.easeOut,
        child: AnimatedScale(
        scale: _leaving ? 0.96 : 1,
        duration: AppMotion.reduced(context) ? Duration.zero : AppMotion.page,
        curve: AppMotion.ease,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // How far below its resting place the logo and name start, so
            // that they first appear centred on the screen. The column is:
            // spacer (30 parts), logo, gap, name, gap, button, spacer (18).
            const brand = _logoHeight + AppSpace.xs + AppTextSize.display;
            const fixed = brand + _actionGap + _actionHeight;
            final spare = math.max(0.0, constraints.maxHeight - fixed);
            final restCentre = spare * 30 / 48 + brand / 2;
            final startDy = constraints.maxHeight / 2 - restCentre;
            return Stack(
              children: [
                // Main content
                Positioned.fill(
                  child: Column(
                    children: [
                      const Spacer(flex: 30),

                      // Logo and name: they arrive at the centre of the
                      // screen, then glide up to this resting place.
                      AnimatedBuilder(
                        animation: _settle,
                        builder: (context, child) => Transform.translate(
                          offset: Offset(0, startDy * (1 - _settle.value)),
                          child: child,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedBagsakAniLogo(progress: _logo, height: _logoHeight),
                            const SizedBox(height: AppSpace.xs),
                            FadeTransition(
                              opacity: _name,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: const Offset(0, 0.35),
                                  end: Offset.zero,
                                ).animate(_name),
                                child: Text(
                                  'BagsakAni',
                                  style: TextStyle(
                                    fontSize: AppTextSize.display,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.primaryGreen,
                                    height: 1.0,
                                    letterSpacing: -0.7,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: _actionGap),

                      // Get started button or loading indicator
                      FadeTransition(
                        opacity: _action,
                        child: SizedBox(
                        width: 236,
                        height: _actionHeight,
                        child: FadeSwitcher(
                          child: _isChecking
                            ? Center(
                                key: const ValueKey('splash-checking'),
                                child: CircularProgressIndicator(
                                  valueColor: AlwaysStoppedAnimation<Color>(AppColors.primaryGreen),
                                  strokeWidth: 2.5,
                                ),
                              )
                            : PressScale(
                                key: const ValueKey('splash-get-started'),
                                child: ElevatedButton(
                                onPressed: _onGetStarted,
                                style: ElevatedButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(AppRadius.lg),
                                  ),
                                ),
                                child: Text(
                                  l10n.getStarted,
                                  style: TextStyle(
                                    fontSize: AppTextSize.headline,
                                    fontWeight: FontWeight.w400,
                                    height: 1,
                                  ),
                                ),
                              ),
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
                        painter: _LandscapePainter(dark: AppColors.isDark, grow: _landscape),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        ),
        ),
      ),
    );
  }
}

/// The splash landscape. Light mode keeps the original illustration colors;
/// dark mode draws the same shapes with BagsakAni palette tokens so the art
/// sits on the dark background like the rest of the app.
class _LandscapePainter extends CustomPainter {
  _LandscapePainter({required this.dark, required this.grow}) : super(repaint: grow);

  final bool dark;

  /// 0 → 1 over the launch: the hills rise, then the stem grows, then the
  /// leaves unfold from where they join the stem.
  final Animation<double> grow;

  static const Curve _hillCurve = Interval(0, 0.5, curve: Curves.easeOutCubic);
  static const Curve _stemCurve = Interval(0.35, 0.75, curve: Curves.easeOut);
  static const Curve _leafCurve = Interval(0.6, 1, curve: Curves.easeOutBack);

  /// Draws [draw] scaled by [t] around [anchor], so a leaf opens from its base.
  void _unfold(Canvas canvas, Offset anchor, double t, VoidCallback draw) {
    if (t <= 0) return;
    canvas.save();
    canvas.translate(anchor.dx, anchor.dy);
    canvas.scale(t);
    canvas.translate(-anchor.dx, -anchor.dy);
    draw();
    canvas.restore();
  }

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

    final hillT = _hillCurve.transform(grow.value);
    final stemT = _stemCurve.transform(grow.value);
    final leafT = _leafCurve.transform(grow.value);

    canvas.save();
    canvas.translate(0, (1 - hillT) * size.height * 0.6);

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
    canvas.restore();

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

    if (stemT > 0) {
      for (final metric in stem.computeMetrics()) {
        canvas.drawPath(metric.extractPath(0, metric.length * stemT), stemPaint);
      }
    }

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

    // Leaf vein
    final leafVeinPaint = Paint()
      ..color = veinColor
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;

    _unfold(canvas, Offset(size.width * 0.91, size.height * 0.61), leafT, () {
      canvas.drawPath(leftLeaf, Paint()..color = leftLeafColor);
      canvas.drawLine(
        Offset(size.width * 0.735, size.height * 0.39),
        Offset(size.width * 0.90, size.height * 0.58),
        leafVeinPaint,
      );
    });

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

    _unfold(canvas, Offset(size.width * 0.92, size.height * 0.43), leafT, () {
      canvas.drawPath(rightLeaf, Paint()..color = rightLeafColor);
      // Upper leaf vein
      canvas.drawLine(
        Offset(size.width * 0.93, size.height * 0.41),
        Offset(size.width * 0.99, size.height * 0.21),
        leafVeinPaint,
      );
    });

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

    _unfold(canvas, Offset(size.width * 0.92, size.height * 0.54), leafT, () {
      canvas.drawPath(smallLeaf, Paint()..color = smallLeafColor);
    });
  }

  @override
  bool shouldRepaint(covariant _LandscapePainter oldDelegate) {
    return oldDelegate.dark != dark;
  }
}
