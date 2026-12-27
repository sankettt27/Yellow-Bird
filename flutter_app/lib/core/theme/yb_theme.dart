import 'package:material_ui/material_ui.dart';
import 'yb_colors.dart';
import 'yb_spacing.dart';

/// YellowBird Material 3 theme configuration for the authenticated mobile portals.
/// Splash Screen and Login Screen preserve their own exact dedicated visual rules.
class YbTheme {
  const YbTheme._();

  static ThemeData get lightTheme {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: YbColors.brand400,
      brightness: Brightness.light,
      primary: YbColors.inkPrimary,
      onPrimary: Colors.white,
      secondary: YbColors.brand400,
      onSecondary: YbColors.inkPrimary,
      surface: YbColors.surfaceWarm,
      onSurface: YbColors.inkPrimary,
      error: YbColors.errorText,
      onError: Colors.white,
      outline: YbColors.borderWarm,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: YbColors.surfaceWarm,
      textTheme: const TextTheme(
        headlineMedium: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
          color: YbColors.inkPrimary,
        ),
        titleLarge: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          color: YbColors.inkPrimary,
        ),
        titleMedium: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: YbColors.inkPrimary,
        ),
        bodyLarge: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w500,
          height: 1.4,
          color: YbColors.inkPrimary,
        ),
        bodyMedium: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w400,
          height: 1.4,
          color: YbColors.inkSecondary,
        ),
        bodySmall: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: YbColors.inkMuted,
        ),
        labelLarge: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: YbColors.inkPrimary,
        ),
        labelSmall: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: YbColors.inkMuted,
        ),
      ),
      cardTheme: CardThemeData(
        color: YbColors.surfaceCard,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(YbSpacing.radiusLg),
          side: const BorderSide(color: YbColors.borderWarm),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: YbColors.borderWarm,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: YbColors.surfaceCard,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(YbSpacing.radiusMd),
          borderSide: const BorderSide(color: YbColors.borderWarm),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(YbSpacing.radiusMd),
          borderSide: const BorderSide(color: YbColors.borderWarm),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(YbSpacing.radiusMd),
          borderSide: const BorderSide(color: YbColors.brand600, width: 1.6),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(YbSpacing.radiusMd),
          borderSide: const BorderSide(color: YbColors.errorText),
        ),
        hintStyle: const TextStyle(color: YbColors.inkMuted, fontSize: 14),
      ),
    );
  }
}
