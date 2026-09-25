import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import '../widgets/motion.dart';
import 'app_colors.dart';

/// BagsakAni's shared look: the BagsakAni palette and Poppins, tuned so older
/// buyers and sellers can read every screen and hit every button comfortably.
///
/// [light] and [dark] are built by the same [_build] from an [AppPalette], so
/// the two modes differ only in color values, never in component styling.
///
/// Both the app ([MaterialApp] in main.dart) and the layout tests use
/// [AppTheme.light] and [AppTheme.comfortText], so the overflow tests check the
/// sizes people actually see.
class AppTheme {
  const AppTheme._();

  /// Every screen's text is drawn this much larger than its written size.
  /// Most screens set small sizes (11–13) by hand; this lifts all of them
  /// together so the hierarchy between sizes stays the same.
  static const double textBoost = 1.1;

  /// Upper limit for the boost combined with the phone's own font-size
  /// setting, so a very large system font can't break every layout.
  static const double maxTextScale = 1.6;

  /// Smallest comfortable tap target.
  static const double minTap = 48;

  static ThemeData light() => _build(AppPalette.light);

  static ThemeData dark() => _build(AppPalette.dark);

  static ThemeData _build(AppPalette p) {
    final primary = p.primaryGreen;
    final text = p.primaryText;
    final softText = p.secondaryText;
    final border = p.border;

    final colorScheme = ColorScheme(
      brightness: p.brightness,
      primary: primary,
      onPrimary: p.onPrimary,
      primaryContainer: p.elevatedSurface,
      onPrimaryContainer: text,
      secondary: p.brightAccent,
      onSecondary: p.onPrimary,
      secondaryContainer: p.elevatedSurface,
      onSecondaryContainer: text,
      tertiary: p.lightAccent,
      onTertiary: p.primaryBackground,
      error: p.error,
      onError: p.onPrimary,
      errorContainer: p.error.withValues(alpha: 0.14),
      onErrorContainer: p.error,
      surface: p.surface,
      onSurface: text,
      onSurfaceVariant: softText,
      surfaceContainerLowest: p.primaryBackground,
      surfaceContainerLow: p.surface,
      surfaceContainer: p.surface,
      surfaceContainerHigh: p.elevatedSurface,
      surfaceContainerHighest: p.elevatedSurface,
      outline: border,
      outlineVariant: border,
      shadow: AppColors.shadow,
      scrim: AppColors.shadow,
      inverseSurface: text,
      onInverseSurface: p.primaryBackground,
      inversePrimary: p.lightAccent,
      surfaceTint: Colors.transparent,
    );

    const buttonText = TextStyle(
      fontFamily: 'Poppins',
      fontSize: 15,
      fontWeight: FontWeight.w600,
    );
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    final baseText = p.brightness == Brightness.dark
        ? ThemeData.dark().textTheme
        : ThemeData.light().textTheme;

    return ThemeData(
      useMaterial3: true,
      brightness: p.brightness,
      fontFamily: 'Poppins',
      colorScheme: colorScheme,
      scaffoldBackgroundColor: p.primaryBackground,
      canvasColor: p.surface,
      cardColor: p.surface,
      dividerColor: border,
      hintColor: softText,
      materialTapTargetSize: MaterialTapTargetSize.padded,

      // A short fade + slide between screens. iOS/macOS keep the native
      // transition so the swipe-back gesture still works there.
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: AppPageTransitionsBuilder(),
          TargetPlatform.fuchsia: AppPageTransitionsBuilder(),
          TargetPlatform.linux: AppPageTransitionsBuilder(),
          TargetPlatform.windows: AppPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      visualDensity: VisualDensity.standard,

      textTheme: baseText.apply(
        bodyColor: text,
        displayColor: text,
        fontFamily: 'Poppins',
      ),

      iconTheme: IconThemeData(color: softText),

      appBarTheme: AppBarTheme(
        centerTitle: true,
        elevation: 0,
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        foregroundColor: primary,
        iconTheme: IconThemeData(color: primary, size: 26),
        titleTextStyle: TextStyle(
          fontFamily: 'Poppins',
          fontSize: 19,
          fontWeight: FontWeight.w700,
          color: primary,
        ),
      ),

      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: p.onPrimary,
          disabledBackgroundColor: border,
          disabledForegroundColor: softText,
          minimumSize: const Size(minTap, 52),
          textStyle: buttonText.copyWith(fontSize: 16),
          shape: buttonShape,
          elevation: 0,
        ),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: p.onPrimary,
          disabledBackgroundColor: border,
          disabledForegroundColor: softText,
          minimumSize: const Size(minTap, 52),
          textStyle: buttonText.copyWith(fontSize: 16),
          shape: buttonShape,
        ),
      ),

      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: primary,
          minimumSize: const Size(minTap, minTap),
          textStyle: buttonText,
          side: BorderSide(color: primary, width: 1.5),
          shape: buttonShape,
        ),
      ),

      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primary,
          minimumSize: const Size(minTap, 44),
          textStyle: buttonText,
        ),
      ),

      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(minTap, minTap),
          iconSize: 24,
        ),
      ),

      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: primary,
        foregroundColor: p.onPrimary,
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.inputBackground,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        labelStyle: TextStyle(fontSize: 15, color: softText),
        hintStyle: TextStyle(fontSize: 15, color: softText),
        prefixIconColor: softText,
        suffixIconColor: softText,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: primary, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.error, width: 2),
        ),
      ),

      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? primary : null,
        ),
        checkColor: WidgetStatePropertyAll(p.onPrimary),
        side: BorderSide(color: softText, width: 1.6),
      ),

      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? primary : softText,
        ),
      ),

      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? p.onPrimary : softText,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? primary
              : p.elevatedSurface,
        ),
        trackOutlineColor: WidgetStatePropertyAll(border),
      ),

      listTileTheme: ListTileThemeData(
        iconColor: primary,
        minVerticalPadding: 12,
        titleTextStyle: TextStyle(
          fontFamily: 'Poppins',
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: text,
        ),
        subtitleTextStyle: TextStyle(
          fontFamily: 'Poppins',
          fontSize: 13,
          color: softText,
        ),
      ),

      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          fontFamily: 'Poppins',
          fontSize: 19,
          fontWeight: FontWeight.w700,
          color: text,
        ),
        contentTextStyle: TextStyle(
          fontFamily: 'Poppins',
          fontSize: 15,
          height: 1.4,
          color: text,
        ),
      ),

      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        modalBackgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: border,
      ),

      popupMenuTheme: PopupMenuThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        textStyle: TextStyle(fontFamily: 'Poppins', fontSize: 15, color: text),
      ),

      cardTheme: CardThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
      ),

      chipTheme: ChipThemeData(
        backgroundColor: p.surface,
        selectedColor: p.elevatedSurface,
        disabledColor: p.inputBackground,
        side: BorderSide(color: border),
        labelStyle: TextStyle(fontFamily: 'Poppins', color: text),
        secondaryLabelStyle: TextStyle(fontFamily: 'Poppins', color: text),
        checkmarkColor: primary,
      ),

      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.elevatedSurface,
        contentTextStyle: TextStyle(fontFamily: 'Poppins', color: text),
        actionTextColor: p.brightAccent,
      ),

      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: p.elevatedSurface,
      ),

      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: p.surface,
        selectedItemColor: primary,
        unselectedItemColor: softText,
      ),

      tabBarTheme: TabBarThemeData(
        labelColor: primary,
        unselectedLabelColor: softText,
        indicatorColor: primary,
        dividerColor: border,
        labelStyle: const TextStyle(
          fontFamily: 'Poppins',
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: const TextStyle(
          fontFamily: 'Poppins',
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
      ),

      textSelectionTheme: TextSelectionThemeData(
        cursorColor: primary,
        selectionColor: p.lightAccent.withValues(alpha: 0.4),
        selectionHandleColor: primary,
      ),

      datePickerTheme: DatePickerThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
      ),

      timePickerTheme: TimePickerThemeData(backgroundColor: p.surface),

      dividerTheme: DividerThemeData(color: border, thickness: 1),

      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: primary,
        linearTrackColor: p.elevatedSurface,
      ),
    );
  }

  /// Wraps the app so every screen gets [textBoost] on top of the phone's own
  /// font-size setting (capped at [maxTextScale]).
  static Widget comfortText(BuildContext context, Widget child) {
    final media = MediaQuery.of(context);
    final deviceScale = media.textScaler.scale(100) / 100;
    final scale = (deviceScale * textBoost).clamp(1.0, maxTextScale);
    return MediaQuery(
      data: media.copyWith(textScaler: TextScaler.linear(scale)),
      child: child,
    );
  }
}
