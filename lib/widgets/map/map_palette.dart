import 'package:flutter/material.dart';

/// Colours for the buyer Map experience and the buyer bottom navigation.
///
/// A dark surface with an orange accent, built from BagSakAni's own tones: the
/// surfaces are deepened from the brand's text green (#26352B) and the accent
/// is the orange already used for Bagsak Presyo, so the map reads as a
/// BagSakAni feature rather than a borrowed theme.
class MapPalette {
  const MapPalette._();

  /// Screen background behind lists and the floating navigation bar.
  static const Color background = Color(0xFF121714);

  /// Search bar, chips, cards, map buttons and the navigation bar.
  static const Color surface = Color(0xFF1C231F);

  /// Slightly lifted surface, e.g. pressed states and inner panels.
  static const Color surfaceRaised = Color(0xFF26302A);

  static const Color outline = Color(0xFF36423B);

  /// Brand orange (Bagsak Presyo), used for fills with white text.
  static const Color accent = Color(0xFFEF6C00);

  /// A lighter orange for icons and text drawn directly on dark surfaces.
  static const Color accentOnDark = Color(0xFFFF9A4D);

  /// Translucent orange for the active navigation pill and selected halos.
  static const Color accentSoft = Color(0x33EF6C00);

  static const Color onSurface = Color(0xFFF4F7F5);
  static const Color onSurfaceMuted = Color(0xFFAEB9B2);

  /// Status colours tuned for legibility on the dark surface.
  static const Color open = Color(0xFF6BD68A);
  static const Color closed = Color(0xFFFF8A80);
}
