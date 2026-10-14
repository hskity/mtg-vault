import 'package:flutter/material.dart';

abstract final class AppTheme {
  static const background = Color(0xFF101319);
  static const surface = Color(0xFF1C2029);
  static const accent = Color(0xFFB6F36B);

  static final dark = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: background,
    colorScheme: ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.dark,
    ).copyWith(primary: accent, surface: surface),
    appBarTheme: const AppBarTheme(
      backgroundColor: background,
      foregroundColor: Colors.white,
      elevation: 0,
    ),
  );
}
