import 'package:flutter/material.dart';

/// Spacing scale for padding, gaps and margins. Every gap in the app is one
/// of these steps, so related things sit close and separate groups breathe.
///
/// Use the step that matches the relationship, not a pixel count:
/// [xs] between an icon and its label, [sm] inside a compact group,
/// [md] between fields of one form, [lg] for screen and card padding,
/// [xl] / [xxl] between sections.
class AppSpace {
  const AppSpace._();

  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

/// Corner radius scale.
///
/// [xs] tiny tags, [sm] chips and thumbnails, [md] buttons and inputs,
/// [lg] cards, sheets and banners, [xl] large hero panels, [pill] fully
/// rounded badges and toggles.
class AppRadius {
  const AppRadius._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double pill = 999;
}

/// Font sizes of the type scale, before the app-wide text boost
/// ([AppTheme.textBoost]). [AppTheme] builds its text roles from these, and
/// any style that cannot use a role picks one of these sizes, never a value
/// of its own.
///
/// [caption] is the floor: nothing in the app is drawn smaller, because
/// people read it outdoors on budget phones.
class AppTextSize {
  const AppTextSize._();

  /// Badges and fine print.
  static const double caption = 12;

  /// Secondary lines, metadata, helper text, chips.
  static const double small = 13;

  /// Default reading size for body text, list rows and buttons.
  static const double body = 15;

  /// Inputs, emphasized body, card titles.
  static const double bodyLarge = 16;

  /// Screen and section titles.
  static const double title = 18;

  /// Prices and headings that lead a screen.
  static const double headline = 22;

  /// The single most important number on a screen (an order total).
  static const double display = 28;
}

/// Shorthand for the theme's text roles: `context.text.titleMedium`.
extension AppTextContext on BuildContext {
  TextTheme get text => Theme.of(this).textTheme;

  /// [base] grown with the phone's font-size setting, for the few boxes
  /// that must have a fixed height (horizontal rails and chip rows), so
  /// their text is never clipped at large sizes. At the default size it is
  /// [base]; the app's own 1.1 text boost is already designed in.
  double scaledByText(double base) {
    final scale = MediaQuery.textScalerOf(this).scale(1) / 1.1;
    return base * (scale < 1 ? 1 : scale);
  }
}
