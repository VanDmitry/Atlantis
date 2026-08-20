import 'package:flutter/material.dart';

class AtlantisColors {
  static const bgDarkest = Color(0xFF0C181E);
  static const bgDark = Color(0xFF122633);
  static const bgMedium = Color(0xFF1D262B);
  static const border = Color(0xFF373934);
  static const accentBlue = Color(0xFF2A9AAE);
  static const accentGold = Color(0xFFD4AC63);
  static const textPrimary = Color(0xFFE5D596);
  static const textSecondary = Color(0xFF809AAB);
  static const red = Color(0xFFA2312D);
  static const onlineGreen = Color(0xFF4E624E);
  static const bubbleSent = Color(0xFF1A6E94);
  static const bubbleReceived = Color(0xFF243137);
}

ThemeData atlantisTheme() {
  return ThemeData(
    brightness: Brightness.dark,
    scaffoldBackgroundColor: AtlantisColors.bgDarkest,
    colorScheme: const ColorScheme.dark(
      primary: AtlantisColors.accentBlue,
      secondary: AtlantisColors.accentGold,
      surface: AtlantisColors.bgDark,
      error: AtlantisColors.red,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: AtlantisColors.bgDark,
      foregroundColor: AtlantisColors.accentGold,
      elevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(
        color: AtlantisColors.accentGold,
        fontSize: 20,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.5,
      ),
    ),
    cardTheme: CardThemeData(
      color: AtlantisColors.bgDark,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: const BorderSide(color: AtlantisColors.border, width: 1),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AtlantisColors.bgMedium,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: const BorderSide(color: AtlantisColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: const BorderSide(color: AtlantisColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: const BorderSide(color: AtlantisColors.accentBlue, width: 2),
      ),
      labelStyle: const TextStyle(color: AtlantisColors.textSecondary),
      hintStyle: const TextStyle(color: AtlantisColors.textSecondary),
    ),
    textTheme: const TextTheme(
      bodyLarge: TextStyle(color: AtlantisColors.textPrimary),
      bodyMedium: TextStyle(color: AtlantisColors.textPrimary),
      bodySmall: TextStyle(color: AtlantisColors.textSecondary),
      titleLarge: TextStyle(color: AtlantisColors.accentGold, fontWeight: FontWeight.bold),
      titleMedium: TextStyle(color: AtlantisColors.accentGold),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: AtlantisColors.accentBlue,
        foregroundColor: AtlantisColors.textPrimary,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        textStyle: const TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AtlantisColors.accentBlue,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AtlantisColors.accentGold,
        side: const BorderSide(color: AtlantisColors.border),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: AtlantisColors.bgMedium,
      contentTextStyle: TextStyle(color: AtlantisColors.textPrimary),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AtlantisColors.accentGold,
    ),
    listTileTheme: const ListTileThemeData(
      textColor: AtlantisColors.textPrimary,
      iconColor: AtlantisColors.accentGold,
    ),
    dividerTheme: const DividerThemeData(color: AtlantisColors.border),
  );
}
