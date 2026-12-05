import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// The status lines shown while a freshness scan is running.
///
/// The backend answers a scan in one response, so these steps pace the wait
/// visually; "Assessment complete" is only ever shown once the real result
/// has arrived ([FreshnessScanAnimation.complete]).
String get kScanStepScanning => l10n.scanningProduct;
String get kScanStepAnalyzing => l10n.analyzingFreshness;
String get kScanStepChecking => l10n.checkingProductCondition;
String get kScanStepComplete => l10n.assessmentComplete;

/// Scanning preview for the AI freshness scan: the photo being scanned in a
/// rounded frame with a soft glow, a scan line sweeping top to bottom, a few
/// drifting light particles and animated status text.
///
/// Everything is driven by tickers (no timers), so it stops with the widget
/// and stays cheap on phones. With "reduce motion" enabled the sweep and
/// particles are left out and only the status text changes.
class FreshnessScanAnimation extends StatefulWidget {
  final Uint8List imageBytes;

  /// Set once the backend has answered with a result. The line stops, the
  /// status reads [kScanStepComplete] and [onCompleteShown] fires shortly after.
  final bool complete;
  final VoidCallback? onCompleteShown;

  final double height;

  const FreshnessScanAnimation({
    super.key,
    required this.imageBytes,
    this.complete = false,
    this.onCompleteShown,
    this.height = 210,
  });

  @override
  State<FreshnessScanAnimation> createState() => _FreshnessScanAnimationState();
}

class _FreshnessScanAnimationState extends State<FreshnessScanAnimation> with TickerProviderStateMixin {
  /// One sweep of the scan line (and one pulse of the glow).
  late final AnimationController _sweep =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  /// Paces the status text: scanning -> analyzing -> checking, then holds.
  late final AnimationController _steps =
      AnimationController(vsync: this, duration: const Duration(seconds: 9));

  /// The short "Assessment complete" beat before the result replaces the preview.
  late final AnimationController _done =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  @override
  void initState() {
    super.initState();
    _sweep.repeat();
    _steps.forward();
    if (widget.complete) _finish();
  }

  @override
  void didUpdateWidget(covariant FreshnessScanAnimation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.complete && !oldWidget.complete) _finish();
  }

  void _finish() {
    _sweep.stop();
    _steps.stop();
    _done.forward(from: 0).whenCompleteOrCancel(() {
      if (mounted && _done.isCompleted) widget.onCompleteShown?.call();
    });
  }

  @override
  void dispose() {
    _sweep.dispose();
    _steps.dispose();
    _done.dispose();
    super.dispose();
  }

  String get _status {
    if (widget.complete) return kScanStepComplete;
    final t = _steps.value;
    if (t < 0.25) return kScanStepScanning;
    if (t < 0.6) return kScanStepAnalyzing;
    return kScanStepChecking;
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final accent = AppColors.brightAccent;
    final radius = BorderRadius.circular(AppRadius.lg);

    return Semantics(
      liveRegion: true,
      label: l10n.freshnessScanInProgress,
      child: AnimatedBuilder(
        animation: Listenable.merge([_sweep, _steps, _done]),
        builder: (context, _) {
          // 0..1..0 once per sweep, for the glow pulse.
          final pulse = 0.5 - 0.5 * math.cos(_sweep.value * 2 * math.pi);
          final glow = widget.complete ? 1.0 - 0.5 * _done.value : 0.35 + 0.45 * pulse;
          final frameColor = widget.complete ? AppColors.success : accent;

          return Column(
            key: const Key('freshnessScanAnimation'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: widget.height,
                width: double.infinity,
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(color: frameColor.withValues(alpha: 0.55 + 0.45 * glow), width: 2),
                  boxShadow: [
                    BoxShadow(
                      color: frameColor.withValues(alpha: 0.18 + 0.30 * glow),
                      blurRadius: 10 + 10 * glow,
                      spreadRadius: 0.5 + 1.5 * glow,
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.memory(
                        widget.imageBytes,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => ColoredBox(color: AppColors.elevatedSurface),
                      ),
                      // Slight green veil so the sweep reads on bright photos.
                      ColoredBox(color: AppColors.primaryGreen.withValues(alpha: widget.complete ? 0.10 : 0.16)),
                      if (!reduceMotion && !widget.complete)
                        CustomPaint(
                          painter: _ScanPainter(progress: _sweep.value, color: accent, highlight: AppColors.lightAccent),
                        ),
                      _Corners(color: frameColor),
                      if (widget.complete)
                        Center(
                          child: Opacity(
                            opacity: _done.value,
                            child: Transform.scale(
                              scale: 0.8 + 0.2 * _done.value,
                              child: Container(
                                padding: const EdgeInsets.all(AppSpace.md),
                                decoration: BoxDecoration(color: AppColors.success, shape: BoxShape.circle),
                                child: Icon(Icons.check_rounded, color: AppColors.onStatus, size: 30),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.md),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    widget.complete ? Icons.check_circle_outline : Icons.document_scanner_outlined,
                    size: 18,
                    color: widget.complete ? AppColors.success : AppColors.primaryGreen,
                  ),
                  const SizedBox(width: AppSpace.sm),
                  Flexible(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: Text(
                        _status,
                        key: ValueKey(_status),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppTextSize.small,
                          fontWeight: FontWeight.w700,
                          color: widget.complete ? AppColors.success : AppColors.primaryText,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Scan line with a soft trailing glow, plus a few drifting particles.
class _ScanPainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color highlight;

  _ScanPainter({required this.progress, required this.color, required this.highlight});

  // Fixed particle layout (fractions of the frame), so nothing is random.
  static const List<Offset> _particles = [
    Offset(0.12, 0.30), Offset(0.28, 0.72), Offset(0.44, 0.18), Offset(0.58, 0.55),
    Offset(0.71, 0.84), Offset(0.83, 0.36), Offset(0.92, 0.66), Offset(0.36, 0.46),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height * progress;

    // Glow trailing above the line (it moves downward).
    final trail = math.min(56.0, size.height * 0.3);
    final trailRect = Rect.fromLTRB(0, y - trail, size.width, y);
    canvas.drawRect(
      trailRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.0), color.withValues(alpha: 0.38)],
        ).createShader(trailRect),
    );

    // The line itself: a near-white core (reads on bright and dark photos)
    // fading out at both ends.
    // White in both themes: the line sits on a photo, not on the app surface.
    final core = Color.lerp(highlight, AppPalette.light.surface, 0.55)!;
    final lineRect = Rect.fromLTWH(0, y - 1.5, size.width, 3);
    canvas.drawRect(
      lineRect,
      Paint()
        ..shader = LinearGradient(colors: [
          core.withValues(alpha: 0.0),
          core,
          core,
          core.withValues(alpha: 0.0),
        ], stops: const [0.0, 0.15, 0.85, 1.0]).createShader(lineRect),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, y - 4, size.width, 8),
      Paint()
        ..color = color.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );

    // Particles light up as the line passes them, then fade.
    final dot = Paint();
    for (var i = 0; i < _particles.length; i++) {
      final p = _particles[i];
      final py = p.dy * size.height;
      final distance = (y - py) / size.height; // > 0 once the line has passed
      if (distance < 0 || distance > 0.35) continue;
      final fade = 1 - distance / 0.35;
      final drift = 6 * distance * (i.isEven ? 1 : -1);
      dot.color = highlight.withValues(alpha: 0.85 * fade);
      canvas.drawCircle(Offset(p.dx * size.width + drift, py - 10 * distance), 1.6 + 1.2 * fade, dot);
    }
  }

  @override
  bool shouldRepaint(_ScanPainter old) => old.progress != progress || old.color != color;
}

/// Viewfinder corner brackets.
class _Corners extends StatelessWidget {
  final Color color;

  const _Corners({required this.color});

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _CornerPainter(color));
}

class _CornerPainter extends CustomPainter {
  final Color color;

  _CornerPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 10.0;
    final len = math.min(22.0, size.shortestSide * 0.12);
    final paint = Paint()
      ..color = color
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final l = inset, t = inset, r = size.width - inset, b = size.height - inset;
    final path = Path()
      ..moveTo(l, t + len)
      ..lineTo(l, t)
      ..lineTo(l + len, t)
      ..moveTo(r - len, t)
      ..lineTo(r, t)
      ..lineTo(r, t + len)
      ..moveTo(r, b - len)
      ..lineTo(r, b)
      ..lineTo(r - len, b)
      ..moveTo(l + len, b)
      ..lineTo(l, b)
      ..lineTo(l, b - len);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_CornerPainter old) => old.color != color;
}
