import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// The official BagsakAni logo (cart, growing plant and map-pin outline),
/// always drawn at its original proportions on a transparent background.
class BagsakAniLogo extends StatelessWidget {
  const BagsakAniLogo({super.key, this.height = 80, this.fallbackIcon = Icons.eco_outlined});

  static const String assetPath = 'assets/images/branding/bagsakani_logo.png';

  final double height;

  /// Shown only if the image cannot be loaded.
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      // The width is known up front (the artwork is 719 × 828), so the text
      // beside the logo never jumps sideways when the image finishes loading.
      width: height * AnimatedBagsakAniLogo.aspectRatio,
      child: Image.asset(
        assetPath,
        height: height,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        semanticLabel: l10n.bagsakaniLogo,
        // Fades in if it was not already in memory; instant otherwise.
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded) return child;
          return AnimatedOpacity(
            opacity: frame == null ? 0 : 1,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            child: child,
          );
        },
        errorBuilder: (context, error, stackTrace) =>
            Icon(fallbackIcon, size: height * 0.65, color: AppColors.primaryGreen),
      ),
    );
  }
}

/// The BagsakAni logo, animated by [progress] (0 → 1): the cart, map pin and
/// fields are drawn in by a sweep that starts at the pin's tip, then the
/// plant grows out of the fields and settles with one small sway.
///
/// It is the same artwork as [BagsakAniLogo], cut into two layers that line
/// up exactly, so at 1 it is pixel-for-pixel the official logo.
class AnimatedBagsakAniLogo extends StatelessWidget {
  const AnimatedBagsakAniLogo({super.key, required this.progress, this.height = 80});

  static const String basePath = 'assets/images/branding/bagsakani_logo_base.png';
  static const String plantPath = 'assets/images/branding/bagsakani_logo_plant.png';

  /// Width ÷ height of the artwork (719 × 828).
  static const double aspectRatio = 719 / 828;

  /// Where the stem leaves the fields, as an [Alignment] inside the artwork.
  static const Alignment _stemBase = Alignment(0.09, 0.05);

  static const Curve _drawCurve = Interval(0, 0.62, curve: Curves.easeInOut);
  static const Curve _growCurve = Interval(0.5, 0.86, curve: Curves.easeOutBack);

  static final Animatable<double> _sway = TweenSequence<double>([
    TweenSequenceItem(tween: ConstantTween(-0.12), weight: 50),
    TweenSequenceItem(tween: Tween(begin: -0.12, end: 0.07), weight: 22),
    TweenSequenceItem(tween: Tween(begin: 0.07, end: -0.03), weight: 14),
    TweenSequenceItem(tween: Tween(begin: -0.03, end: 0.0), weight: 14),
  ]);

  final Animation<double> progress;
  final double height;

  Widget _layer(String path, {String? label}) => Image.asset(
        path,
        height: height,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        semanticLabel: label,
        excludeFromSemantics: label == null,
        errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
      );

  @override
  Widget build(BuildContext context) {
    final base = _layer(basePath, label: l10n.bagsakaniLogo);
    final plant = _layer(plantPath);
    return SizedBox(
      height: height,
      width: height * aspectRatio,
      child: AnimatedBuilder(
        animation: progress,
        builder: (context, _) {
          final t = progress.value;
          final draw = _drawCurve.transform(t);
          final grow = _growCurve.transform(t);
          return Stack(
            fit: StackFit.expand,
            children: [
              if (draw >= 1)
                base
              else if (draw > 0)
                ShaderMask(
                  blendMode: BlendMode.dstIn,
                  // Starts at the bottom (the pin's tip) and sweeps clockwise.
                  shaderCallback: (rect) => SweepGradient(
                    colors: [AppColors.onPrimary, AppColors.onPrimary.withValues(alpha: 0)],
                    stops: [draw, math.min(1, draw + 0.04)],
                    transform: const GradientRotation(math.pi / 2),
                  ).createShader(rect),
                  child: base,
                ),
              if (grow > 0)
                Transform.rotate(
                  angle: _sway.transform(t),
                  alignment: _stemBase,
                  child: Transform.scale(
                    scale: grow,
                    alignment: _stemBase,
                    child: plant,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
