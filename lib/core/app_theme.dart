import 'package:flutter/material.dart';

/// Shared visual identity; camera quality and error colors keep their meaning.
abstract final class AppTheme {
  static const background = Color(0xFF0B121B);
  static const surface = Color(0xFF152330);
  static const accent = Color(0xFFF2C56D);
  static const foreground = Color(0xFFF8F3E8);
  static const muted = Color(0xFFA9B9C8);
  static const headingFamily = 'RobotoCondensed';

  static final dark = _dark();

  static ThemeData _dark() {
    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: background,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: accent,
            brightness: Brightness.dark,
          ).copyWith(
            primary: accent,
            onPrimary: background,
            primaryContainer: surface,
            onPrimaryContainer: accent,
            secondary: muted,
            onSecondary: background,
            secondaryContainer: surface,
            onSecondaryContainer: foreground,
            surface: surface,
            surfaceDim: background,
            surfaceBright: surface,
            surfaceContainerLowest: background,
            surfaceContainerLow: surface,
            surfaceContainer: surface,
            surfaceContainerHigh: surface,
            surfaceContainerHighest: surface,
            surfaceTint: Colors.transparent,
            onSurface: foreground,
            onSurfaceVariant: muted,
            outline: muted,
          ),
      appBarTheme: const AppBarTheme(
        backgroundColor: background,
        foregroundColor: foreground,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      cardTheme: const CardThemeData(color: surface),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: surface,
        contentTextStyle: TextStyle(color: foreground),
        actionTextColor: accent,
      ),
    );
    final text = base.textTheme.apply(
      bodyColor: foreground,
      displayColor: foreground,
    );
    TextStyle? heading(TextStyle? style) =>
        style?.copyWith(fontFamily: headingFamily, fontWeight: FontWeight.w700);
    return base.copyWith(
      textTheme: text.copyWith(
        displayLarge: heading(text.displayLarge),
        displayMedium: heading(text.displayMedium),
        displaySmall: heading(text.displaySmall),
        headlineLarge: heading(text.headlineLarge),
        headlineMedium: heading(text.headlineMedium),
        headlineSmall: heading(text.headlineSmall),
        titleLarge: heading(text.titleLarge),
        titleMedium: heading(text.titleMedium),
      ),
    );
  }
}
