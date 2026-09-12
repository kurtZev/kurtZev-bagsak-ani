/// Responsive building blocks for BagSakAni.
///
/// House rule: no UI component may introduce horizontal or vertical overflow.
/// Before adding or changing a widget, check it against the widths the app
/// supports (320 / 360 / 390 / 412 / 480 / 600+ / tablet) with long, real-world
/// data - seller names, produce lists, addresses, prices.
///
/// In practice that means:
///   * every [Row] that mixes dynamic text with another widget wraps the text
///     in [Expanded] or [Flexible] so it can shrink or wrap;
///   * groups of chips or badges use [Wrap];
///   * side-by-side blocks that may not fit use [AdaptiveRow];
///   * card grids use [ResponsiveWrapGrid] (a minimum item width, not a fixed
///     column count);
///   * label/value rows use [LabelValueRow];
///   * screens keep their [SafeArea] and stay scrollable.
///
/// `test/responsive_screens_test.dart` renders every screen at each supported
/// width and fails on any RenderFlex overflow, so regressions are caught before
/// they ship. Add new screens to that list.
library;

import 'package:flutter/material.dart';

enum DeviceType {
  mobile,
  tablet,
  desktop,
}

class ResponsiveBreakpoints {
  static const double mobileMax = 650.0;
  static const double tabletMax = 1024.0;
  static const double desktopMaxWidth = 1350.0;
  static const double formMaxWidth = 600.0;
  static const double modalMaxWidth = 520.0;
}

class Responsive {
  static bool isMobile(BuildContext context) =>
      MediaQuery.sizeOf(context).width < ResponsiveBreakpoints.mobileMax;

  static bool isTablet(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return width >= ResponsiveBreakpoints.mobileMax &&
        width < ResponsiveBreakpoints.tabletMax;
  }

  static bool isDesktop(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= ResponsiveBreakpoints.tabletMax;

  static bool isWide(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= 1440.0;

  static DeviceType getDeviceType(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width < ResponsiveBreakpoints.mobileMax) {
      return DeviceType.mobile;
    }
    if (width < ResponsiveBreakpoints.tabletMax) {
      return DeviceType.tablet;
    }
    return DeviceType.desktop;
  }

  static double value<T extends num>({
    required BuildContext context,
    required T mobile,
    T? tablet,
    required T desktop,
  }) {
    if (isDesktop(context)) return desktop.toDouble();
    if (isTablet(context)) return (tablet ?? desktop).toDouble();
    return mobile.toDouble();
  }

  static int gridColumns({
    required BuildContext context,
    int mobile = 2,
    int tablet = 3,
    int desktop = 4,
    int wide = 5,
  }) {
    final width = MediaQuery.sizeOf(context).width;
    if (width >= 1440) return wide;
    if (width >= ResponsiveBreakpoints.tabletMax) return desktop;
    if (width >= ResponsiveBreakpoints.mobileMax) return tablet;
    return mobile;
  }
}

/// A widget that conditionally builds layouts based on available width constraints.
class ResponsiveLayout extends StatelessWidget {
  final Widget Function(BuildContext context, BoxConstraints constraints) mobile;
  final Widget Function(BuildContext context, BoxConstraints constraints)? tablet;
  final Widget Function(BuildContext context, BoxConstraints constraints) desktop;

  const ResponsiveLayout({
    super.key,
    required this.mobile,
    this.tablet,
    required this.desktop,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= ResponsiveBreakpoints.tabletMax) {
          return desktop(context, constraints);
        }
        if (constraints.maxWidth >= ResponsiveBreakpoints.mobileMax) {
          return (tablet ?? desktop)(context, constraints);
        }
        return mobile(context, constraints);
      },
    );
  }
}

/// Wraps content in a centered container with reasonable max-width constraints on wide screens,
/// preventing stretched or letterboxed layouts on desktop monitors.
class ResponsiveContent extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  final EdgeInsetsGeometry? padding;
  final Color? backgroundColor;

  const ResponsiveContent({
    super.key,
    required this.child,
    this.maxWidth = ResponsiveBreakpoints.desktopMaxWidth,
    this.padding,
    this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final content = Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );

    if (padding != null || backgroundColor != null) {
      return Container(
        color: backgroundColor,
        padding: padding,
        child: content,
      );
    }

    return content;
  }
}

/// Lays widgets out in as many equal-width columns as the *available* width
/// allows, based on a minimum readable item width rather than a device width.
///
/// Every item is sized to the measured constraints, so the grid can never
/// overflow horizontally: when the parent is too narrow for `n` columns it
/// simply falls back to fewer columns (and finally to a single column).
class ResponsiveWrapGrid extends StatelessWidget {
  final List<Widget> children;

  /// Smallest width an item may be squeezed to before a column is dropped.
  final double minItemWidth;
  final double spacing;
  final double runSpacing;

  /// Optional ceiling on the number of columns (defaults to `children.length`).
  final int? maxColumns;

  const ResponsiveWrapGrid({
    super.key,
    required this.children,
    this.minItemWidth = 150,
    this.spacing = 10,
    this.runSpacing = 10,
    this.maxColumns,
  });

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        if (!available.isFinite || available <= 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (int i = 0; i < children.length; i++) ...[
                if (i > 0) SizedBox(height: runSpacing),
                children[i],
              ],
            ],
          );
        }

        final upperBound = maxColumns ?? children.length;
        int columns = ((available + spacing) / (minItemWidth + spacing)).floor();
        columns = columns.clamp(1, upperBound < 1 ? 1 : upperBound);

        // Floor the item width so rounding can never push a run over the edge.
        final itemWidth =
            ((available - spacing * (columns - 1)) / columns).floorToDouble();

        return Wrap(
          spacing: spacing,
          runSpacing: runSpacing,
          children: children
              .map((child) => SizedBox(
                    width: itemWidth <= 0 ? available : itemWidth,
                    child: child,
                  ))
              .toList(),
        );
      },
    );
  }
}

/// A row that keeps its children side by side while they fit and lets them flow
/// onto the next line when they do not. Unlike a [Row] it can never overflow,
/// and unlike a hard breakpoint it reacts to the *content*, so long dynamic
/// text reflows on its own.
class AdaptiveRow extends StatelessWidget {
  final List<Widget> children;
  final double spacing;
  final double runSpacing;

  /// Applied when everything fits on a single run.
  final WrapAlignment alignment;
  final WrapCrossAlignment crossAxisAlignment;

  const AdaptiveRow({
    super.key,
    required this.children,
    this.spacing = 12,
    this.runSpacing = 10,
    this.alignment = WrapAlignment.spaceBetween,
    this.crossAxisAlignment = WrapCrossAlignment.center,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: spacing,
      runSpacing: runSpacing,
      alignment: alignment,
      crossAxisAlignment: crossAxisAlignment,
      children: children,
    );
  }
}

/// `label` on the left, `value` on the right - the pattern used by every
/// summary/receipt row in the app. Both sides shrink before anything clips, and
/// a long value wraps onto its own line instead of pushing the row off-screen.
class LabelValueRow extends StatelessWidget {
  final Widget label;
  final Widget value;
  final double spacing;
  final CrossAxisAlignment crossAxisAlignment;

  const LabelValueRow({
    super.key,
    required this.label,
    required this.value,
    this.spacing = 12,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: crossAxisAlignment,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(child: label),
        Flexible(
          child: Padding(
            padding: EdgeInsetsDirectional.only(start: spacing),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: value,
            ),
          ),
        ),
      ],
    );
  }
}
