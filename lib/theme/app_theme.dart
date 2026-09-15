import 'package:flutter/material.dart';

/// BagsakAni's shared look: the same greens and Poppins as always, tuned so
/// older buyers and sellers can read every screen and hit every button
/// comfortably.
///
/// Both the app ([MaterialApp] in main.dart) and the layout tests use
/// [AppTheme.light] and [AppTheme.comfortText], so the overflow tests check the
/// sizes people actually see.
class AppTheme {
  const AppTheme._();

  static const Color primary = Color(0xFF175B2A);
  static const Color secondary = Color(0xFF2E7D4F);
  static const Color lightGreen = Color(0xFFE8F2EC);
  static const Color veryLight = Color(0xFFF3F8F4);
  static const Color text = Color(0xFF26352B);
  static const Color softText = Color(0xFF5C665F);
  static const Color border = Color(0xFFD9E5DC);

  /// Every screen's text is drawn this much larger than its written size.
  /// Most screens set small sizes (11–13) by hand; this lifts all of them
  /// together so the hierarchy between sizes stays the same.
  static const double textBoost = 1.1;

  /// Upper limit for the boost combined with the phone's own font-size
  /// setting, so a very large system font can't break every layout.
  static const double maxTextScale = 1.6;

  /// Smallest comfortable tap target.
  static const double minTap = 48;

  static ThemeData light() {
    final colorScheme = ColorScheme.fromSeed(seedColor: primary).copyWith(
      primary: primary,
      secondary: secondary,
    );

    const buttonText = TextStyle(
      fontFamily: 'Poppins',
      fontSize: 15,
      fontWeight: FontWeight.w600,
    );
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );

    return ThemeData(
      useMaterial3: true,
      fontFamily: 'Poppins',
      colorScheme: colorScheme,
      scaffoldBackgroundColor: Colors.white,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,

      textTheme: ThemeData.light().textTheme.apply(
            bodyColor: text,
            displayColor: text,
            fontFamily: 'Poppins',
          ),

      appBarTheme: const AppBarTheme(
        centerTitle: true,
        elevation: 0,
        backgroundColor: Colors.white,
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
          foregroundColor: Colors.white,
          minimumSize: const Size(minTap, 52),
          textStyle: buttonText.copyWith(fontSize: 16),
          shape: buttonShape,
          elevation: 0,
        ),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: Colors.white,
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
          side: const BorderSide(color: primary, width: 1.5),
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

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: veryLight,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        labelStyle: const TextStyle(fontSize: 15, color: softText),
        hintStyle: const TextStyle(fontSize: 15, color: softText),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: primary, width: 2),
        ),
      ),

      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? primary : null,
        ),
        side: const BorderSide(color: softText, width: 1.6),
      ),

      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? primary : softText,
        ),
      ),

      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? Colors.white : null,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? primary : null,
        ),
      ),

      listTileTheme: const ListTileThemeData(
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

      dialogTheme: const DialogThemeData(
        backgroundColor: Colors.white,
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

      tabBarTheme: const TabBarThemeData(
        labelColor: primary,
        unselectedLabelColor: softText,
        indicatorColor: primary,
        labelStyle: TextStyle(
          fontFamily: 'Poppins',
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: TextStyle(
          fontFamily: 'Poppins',
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
      ),

      dividerTheme: const DividerThemeData(color: border, thickness: 1),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: primary),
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
