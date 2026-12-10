import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import '../widgets/motion.dart';
import 'app_colors.dart';
import 'app_tokens.dart';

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
      fontSize: AppTextSize.body,
      fontWeight: FontWeight.w600,
    );
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
    );
    final textTheme = _textTheme(p);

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

      textTheme: textTheme,

      iconTheme: IconThemeData(color: softText),

      // Automatic AppBar back buttons draw the same arrow as AppBackButton.
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (_) => const Icon(Icons.arrow_back_rounded),
      ),

      appBarTheme: AppBarTheme(
        centerTitle: true,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        foregroundColor: primary,
        shape: Border(bottom: BorderSide(color: border)),
        iconTheme: IconThemeData(color: primary, size: 26),
        titleTextStyle: textTheme.titleLarge!.copyWith(color: primary),
      ),

      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: p.onPrimary,
          disabledBackgroundColor: border,
          disabledForegroundColor: softText,
          minimumSize: const Size(minTap, 52),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: AppSpace.md,
          ),
          textStyle: buttonText.copyWith(fontSize: AppTextSize.bodyLarge),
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
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: AppSpace.md,
          ),
          textStyle: buttonText.copyWith(fontSize: AppTextSize.bodyLarge),
          shape: buttonShape,
        ),
      ),

      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: primary,
          // Same height as the filled buttons it is paired with.
          minimumSize: const Size(minTap, 52),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: AppSpace.md,
          ),
          textStyle: buttonText,
          side: BorderSide(color: primary, width: 1.5),
          shape: buttonShape,
        ),
      ),

      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primary,
          minimumSize: const Size(minTap, minTap),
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
        // Field errors and hints wrap instead of ending in "…" on a phone.
        errorMaxLines: 3,
        helperMaxLines: 3,
        hintMaxLines: 2,
        filled: true,
        fillColor: p.inputBackground,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpace.lg,
          vertical: AppSpace.lg,
        ),
        labelStyle: TextStyle(fontSize: AppTextSize.body, color: softText),
        hintStyle: TextStyle(fontSize: AppTextSize.body, color: softText),
        helperStyle: TextStyle(fontSize: AppTextSize.small, color: softText),
        errorStyle: TextStyle(fontSize: AppTextSize.small, color: p.error),
        prefixIconColor: softText,
        suffixIconColor: softText,
        // Inputs use the high-contrast inputBorder so a field's edge stays
        // visible in sunlight; cards keep the softer hairline border.
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: p.inputBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: p.inputBorder),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: primary, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: p.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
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
        titleTextStyle: textTheme.titleSmall,
        subtitleTextStyle: textTheme.bodySmall,
      ),

      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          side: BorderSide(color: border),
        ),
        titleTextStyle: textTheme.titleLarge,
        contentTextStyle: textTheme.bodyMedium,
      ),

      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        modalBackgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
        ),
        dragHandleColor: border,
      ),

      popupMenuTheme: PopupMenuThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        textStyle: textTheme.bodyMedium,
      ),

      cardTheme: CardThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: border),
        ),
      ),

      chipTheme: ChipThemeData(
        backgroundColor: p.surface,
        selectedColor: p.elevatedSurface,
        disabledColor: p.inputBackground,
        side: BorderSide(color: border),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        labelStyle: textTheme.labelMedium,
        secondaryLabelStyle: textTheme.labelMedium,
        checkmarkColor: primary,
      ),

      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.elevatedSurface,
        contentTextStyle: TextStyle(fontFamily: 'Poppins', color: text),
        actionTextColor: p.brightAccent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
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
          fontSize: AppTextSize.body,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: const TextStyle(
          fontFamily: 'Poppins',
          fontSize: AppTextSize.body,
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

  /// The type scale as Material text roles. Screens use these roles
  /// (context.text.titleMedium) instead of hand-picking sizes, so the same
  /// job always looks the same. Sizes come from [AppTextSize].
  static TextTheme _textTheme(AppPalette p) {
    TextStyle role(
      double size,
      FontWeight weight, {
      Color? color,
      double height = 1.35,
    }) =>
        TextStyle(
          fontFamily: 'Poppins',
          fontSize: size,
          fontWeight: weight,
          height: height,
          color: color ?? p.primaryText,
        );

    return TextTheme(
      // The one number a screen is about (an order total).
      displaySmall: role(AppTextSize.display, FontWeight.w700, height: 1.2),
      // Leading heading or price on a screen.
      headlineSmall: role(AppTextSize.headline, FontWeight.w700, height: 1.25),
      // Screen and dialog titles.
      titleLarge: role(AppTextSize.title, FontWeight.w700, height: 1.3),
      // Section headings and card titles.
      titleMedium: role(AppTextSize.bodyLarge, FontWeight.w600),
      // List-row titles and emphasized lines.
      titleSmall: role(AppTextSize.body, FontWeight.w600),
      // Inputs and the main paragraph of a screen.
      bodyLarge: role(AppTextSize.bodyLarge, FontWeight.w400, height: 1.45),
      // Default body text.
      bodyMedium: role(AppTextSize.body, FontWeight.w400, height: 1.45),
      // Secondary lines, metadata and helper text.
      bodySmall: role(AppTextSize.small, FontWeight.w400,
          color: p.secondaryText, height: 1.4),
      // Buttons.
      labelLarge: role(AppTextSize.body, FontWeight.w600),
      // Chips, tabs and status labels.
      labelMedium: role(AppTextSize.small, FontWeight.w600),
      // Badges; the smallest text in the app.
      labelSmall: role(AppTextSize.caption, FontWeight.w600),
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
