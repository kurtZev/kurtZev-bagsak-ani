import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// Skeleton loading primitives for BagsakAni.
///
/// A skeleton only ever stands in for data that is still on its way — it never
/// carries sample text, numbers or images. Screens swap it for the real content
/// (or the existing error / empty state) as soon as their request settles.
///
/// Usage: wrap a group of [SkeletonBox] / [SkeletonCircle] / [SkeletonText]
/// shapes in one [SkeletonShimmer]. The group shares a single animation
/// controller, and nested shimmers reuse the outermost one, so a list of
/// skeleton cards still runs just one ticker.

/// Placeholder colors, derived from the active BagsakAni palette so the
/// skeleton reads as part of the same surface in both themes.
///
/// Light mode: a soft tint of the card border with a slightly darker sweep.
/// Dark mode: a muted raised surface with a slightly lighter sweep.
class SkeletonColors {
  const SkeletonColors._();

  static Color get base => AppColors.isDark
      ? Color.lerp(AppColors.surface, AppColors.border, 0.65)!
      : Color.lerp(AppColors.surface, AppColors.border, 0.55)!;

  static Color get highlight => AppColors.isDark
      ? Color.lerp(AppColors.border, AppColors.secondaryText, 0.14)!
      : Color.lerp(AppColors.border, AppColors.secondaryText, 0.10)!;
}

/// Shared by every skeleton shape under one [SkeletonShimmer]: the sweep's
/// animation (null when motion is reduced) and the box it sweeps across.
class _ShimmerScope extends InheritedWidget {
  const _ShimmerScope({
    required this.animation,
    required this.boxContext,
    required super.child,
  });

  final Animation<double>? animation;
  final BuildContext boxContext;

  static _ShimmerScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ShimmerScope>();

  RenderBox? get box {
    final object = boxContext.findRenderObject();
    return object is RenderBox && object.hasSize ? object : null;
  }

  @override
  bool updateShouldNotify(_ShimmerScope oldWidget) =>
      animation != oldWidget.animation || boxContext != oldWidget.boxContext;
}

/// Runs a slow, soft highlight sweep across every skeleton shape beneath it.
///
/// * Only the placeholder shapes are painted — real card surfaces, borders and
///   headers around them keep their normal look.
/// * One [AnimationController] per group, disposed with the widget. Nested
///   shimmers reuse the outermost one, and each frame only repaints the
///   shapes (nothing is rebuilt).
/// * The ticker is muted automatically when the subtree is offscreen
///   (inactive tab, covered route) because it comes from [TickerMode].
/// * When the platform asks for reduced motion the shapes stay still.
/// * Screen readers hear a single "Loading" label instead of empty shapes.
class SkeletonShimmer extends StatefulWidget {
  final Widget child;

  /// Announced to assistive technology. Pass null to leave the subtree's
  /// semantics untouched (e.g. an image placeholder inside a labelled card).
  final String? semanticLabel;

  const SkeletonShimmer({
    super.key,
    required this.child,
    this.semanticLabel = 'Loading',
  });

  @override
  State<SkeletonShimmer> createState() => _SkeletonShimmerState();
}

class _SkeletonShimmerState extends State<SkeletonShimmer>
    with SingleTickerProviderStateMixin {
  // Unhurried on purpose: a calm sweep reads as "loading", a fast one as
  // "something is wrong".
  static const Duration _period = Duration(milliseconds: 1600);

  AnimationController? _controller;

  AnimationController _ensureController() {
    return _controller ??= AnimationController(vsync: this, duration: _period);
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Widget _wrapSemantics(Widget child) {
    if (widget.semanticLabel == null) return child;
    return Semantics(
      // The English default is swapped for the app language here so the
      // constructor can stay const.
      label: widget.semanticLabel == 'Loading' ? l10n.loading : widget.semanticLabel,
      container: true,
      child: ExcludeSemantics(child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Already inside a shimmering group: its sweep covers these shapes too.
    if (context.getInheritedWidgetOfExactType<_ShimmerScope>() != null) {
      _controller?.stop();
      return _wrapSemantics(widget.child);
    }

    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    Animation<double>? animation;
    if (reduceMotion) {
      _controller?.stop();
    } else {
      final controller = _ensureController();
      if (!controller.isAnimating) controller.repeat();
      animation = controller;
    }

    return _wrapSemantics(
      RepaintBoundary(
        child: Builder(
          builder: (boxContext) => _ShimmerScope(
            animation: animation,
            boxContext: boxContext,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _SlideGradient extends GradientTransform {
  final double percent;
  const _SlideGradient(this.percent);

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) {
    // Travel from fully off the left edge to fully off the right edge.
    final dx = bounds.width * (percent * 2.4 - 1.2);
    return Matrix4.translationValues(dx, 0, 0);
  }
}

/// Paints one placeholder shape. Under a running shimmer the fill is the
/// group's gradient, positioned in the group's coordinate space so every
/// shape shows the same sweep at the same moment.
class _SkeletonShapePainter extends CustomPainter {
  _SkeletonShapePainter({
    required this.scope,
    required this.element,
    required this.base,
    required this.highlight,
    required this.borderRadius,
    required this.circle,
  }) : super(repaint: scope?.animation);

  final _ShimmerScope? scope;
  final BuildContext element;
  final Color base;
  final Color highlight;
  final BorderRadius borderRadius;
  final bool circle;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = base;
    final animation = scope?.animation;
    final groupBox = scope?.box;
    final me = element.findRenderObject();
    if (animation != null &&
        groupBox != null &&
        me is RenderBox &&
        me.attached &&
        groupBox.attached) {
      final offset = me.localToGlobal(Offset.zero, ancestor: groupBox);
      final t = Curves.easeInOut.transform(animation.value);
      paint.shader = LinearGradient(
        begin: const Alignment(-1.0, -0.2),
        end: const Alignment(1.0, 0.2),
        colors: [base, highlight, base],
        stops: const [0.35, 0.5, 0.65],
        transform: _SlideGradient(t),
      ).createShader((Offset.zero & groupBox.size).shift(-offset));
    }

    final rect = Offset.zero & size;
    if (circle) {
      canvas.drawOval(rect, paint);
    } else {
      canvas.drawRRect(borderRadius.toRRect(rect), paint);
    }
  }

  @override
  bool shouldRepaint(_SkeletonShapePainter old) =>
      old.scope != scope ||
      old.base != base ||
      old.highlight != highlight ||
      old.borderRadius != borderRadius ||
      old.circle != circle;
}

/// Lays a shape out like an empty [Container]: fixed where a size is given,
/// otherwise filling bounded space and collapsing in unbounded space.
Widget _shape(
  BuildContext context, {
  double? width,
  double? height,
  BorderRadius borderRadius = BorderRadius.zero,
  bool circle = false,
}) {
  // Only an axis without a fixed size collapses when unbounded — the same
  // rule an empty Container follows.
  return LimitedBox(
    maxWidth: width == null ? 0 : double.infinity,
    maxHeight: height == null ? 0 : double.infinity,
    child: ConstrainedBox(
      constraints: BoxConstraints.expand(width: width, height: height),
      child: CustomPaint(
        painter: _SkeletonShapePainter(
          scope: _ShimmerScope.maybeOf(context),
          element: context,
          base: SkeletonColors.base,
          highlight: SkeletonColors.highlight,
          borderRadius: borderRadius,
          circle: circle,
        ),
      ),
    ),
  );
}

/// A rectangular placeholder block.
class SkeletonBox extends StatelessWidget {
  final double? width;
  final double? height;
  final double radius;
  final BorderRadius? borderRadius;

  const SkeletonBox({
    super.key,
    this.width,
    this.height,
    this.radius = 8,
    this.borderRadius,
  });

  @override
  Widget build(BuildContext context) {
    return _shape(
      context,
      width: width,
      height: height,
      borderRadius: borderRadius ?? BorderRadius.circular(radius),
    );
  }
}

/// A round placeholder (avatars, icon bubbles).
class SkeletonCircle extends StatelessWidget {
  final double size;

  const SkeletonCircle({super.key, required this.size});

  @override
  Widget build(BuildContext context) {
    return _shape(context, width: size, height: size, circle: true);
  }
}

/// One or more text-line placeholders sized from a font size, so a skeleton
/// takes up the same vertical room as the text it stands in for.
class SkeletonText extends StatelessWidget {
  /// Fixed width of each line. When null, [widthFactor] of the available width.
  final double? width;
  final double widthFactor;
  final double fontSize;
  final int lines;

  /// Width of the last line relative to the others (paragraph look).
  final double lastLineFactor;

  /// Where the bar sits inside its line (left for body text, center for
  /// centered headings).
  final Alignment alignment;

  const SkeletonText({
    super.key,
    this.width,
    this.widthFactor = 1,
    this.fontSize = 14,
    this.lines = 1,
    this.lastLineFactor = 0.6,
    this.alignment = Alignment.centerLeft,
  });

  Widget _line(double factor) {
    final bar = SkeletonBox(
      width: width == null ? null : width! * factor,
      height: fontSize * 0.8,
      radius: fontSize * 0.3,
    );
    return SizedBox(
      // Matches the default line height of body text.
      height: fontSize * 1.35,
      child: Align(
        alignment: alignment,
        child: width != null
            ? bar
            : FractionallySizedBox(widthFactor: widthFactor * factor, child: bar),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (lines <= 1) return _line(1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < lines; i++)
          _line(i == lines - 1 ? lastLineFactor : 1),
      ],
    );
  }
}

/// Image-shaped placeholder shown while a network image downloads. It keeps
/// the image's footprint so the layout does not jump when the photo lands.
class SkeletonImage extends StatelessWidget {
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;

  const SkeletonImage({
    super.key,
    this.width,
    this.height,
    this.borderRadius,
  });

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      semanticLabel: null,
      child: SkeletonBox(
        width: width,
        height: height,
        borderRadius: borderRadius ?? BorderRadius.zero,
      ),
    );
  }
}

/// `Image.network` frameBuilder that shows a shimmer until the first frame of
/// the photo is decoded. Use as `frameBuilder: skeletonImageFrameBuilder`.
///
/// The image's own (still empty) render box is kept underneath with the same
/// constraints, so the placeholder takes exactly the footprint the image will
/// occupy and nothing reflows when the photo lands. A failed download never
/// reaches this builder — the image's own `errorBuilder` handles it.
Widget skeletonImageFrameBuilder(
  BuildContext context,
  Widget child,
  int? frame,
  bool wasSynchronouslyLoaded,
) {
  if (wasSynchronouslyLoaded || frame != null) return child;
  return Stack(
    fit: StackFit.passthrough,
    children: [
      child,
      const Positioned.fill(child: SkeletonImage()),
    ],
  );
}
