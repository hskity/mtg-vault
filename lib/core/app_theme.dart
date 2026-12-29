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
      dialogTheme: const DialogThemeData(backgroundColor: surface),
      bottomSheetTheme: const BottomSheetThemeData(
        constraints: BoxConstraints(maxWidth: 680),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbVisibility: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.dragged)
              ? true
              : null,
        ),
        thickness: WidgetStateProperty.all(8),
        radius: const Radius.circular(8),
      ),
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

/// Centers block or scrollable page sections at [maxWidth] on wide displays.
class ResponsivePageBody extends StatelessWidget {
  const ResponsivePageBody({
    super.key,
    required this.child,
    this.maxWidth = 1080,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final double maxWidth;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: SizedBox(
          width: double.infinity,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Constrains a sliver's cross-axis width while keeping viewport scrollbars
/// anchored at the outer edge of the [CustomScrollView].
class DesktopConstrainedSliver extends StatelessWidget {
  const DesktopConstrainedSliver({
    super.key,
    required this.sliver,
    this.maxWidth = 1120,
    this.minHorizontalPadding = 16,
    this.top = 0,
    this.bottom = 0,
  });

  final Widget sliver;
  final double maxWidth;
  final double minHorizontalPadding;
  final double top;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final extra = (constraints.crossAxisExtent - maxWidth) / 2;
        final horizontal = extra > minHorizontalPadding
            ? extra
            : minHorizontalPadding;
        return SliverPadding(
          padding: EdgeInsets.fromLTRB(horizontal, top, horizontal, bottom),
          sliver: sliver,
        );
      },
    );
  }
}
