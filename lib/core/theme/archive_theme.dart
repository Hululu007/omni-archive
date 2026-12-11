import 'package:flutter/material.dart';

import 'archive_design.dart';

abstract final class ArchiveTheme {
  static ThemeData light() {
    const scheme = ColorScheme(
      brightness: Brightness.light,
      primary: ArchiveDesign.ink,
      onPrimary: ArchiveDesign.milk,
      secondary: Color(0xFF4A4740),
      onSecondary: ArchiveDesign.milk,
      error: Color(0xFFB3261E),
      onError: Colors.white,
      surface: ArchiveDesign.background,
      onSurface: ArchiveDesign.ink,
      surfaceContainerLowest: ArchiveDesign.milk,
      surfaceContainerLow: ArchiveDesign.surface,
      surfaceContainer: ArchiveDesign.spinePaper,
      surfaceContainerHigh: Color(0xFFEBE8DF),
      surfaceContainerHighest: Color(0xFFE2DEC9),
      onSurfaceVariant: ArchiveDesign.muted,
      outline: ArchiveDesign.hairline,
      outlineVariant: Color(0xFFEAE7DF),
    );
    return _buildTheme(scheme);
  }

  static ThemeData dark() {
    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: ArchiveDesign.darkInk,
      onPrimary: ArchiveDesign.darkBackground,
      secondary: Color(0xFFC8C5BC),
      onSecondary: ArchiveDesign.darkBackground,
      error: Color(0xFFF2B8B5),
      onError: Color(0xFF601410),
      surface: ArchiveDesign.darkBackground,
      onSurface: ArchiveDesign.darkInk,
      surfaceContainerLowest: ArchiveDesign.darkBackground,
      surfaceContainerLow: ArchiveDesign.darkSurface,
      surfaceContainer: ArchiveDesign.darkRaised,
      surfaceContainerHigh: ArchiveDesign.darkRaisedHigh,
      surfaceContainerHighest: Color(0xFF464646),
      onSurfaceVariant: ArchiveDesign.darkMuted,
      outline: ArchiveDesign.darkOutline,
      outlineVariant: Color(0xFF303030),
    );
    return _buildTheme(scheme);
  }

  static ThemeData _buildTheme(ColorScheme scheme) {
    final isDark = scheme.brightness == Brightness.dark;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      dividerTheme: DividerThemeData(
        color: scheme.outline,
        thickness: 0.7,
        space: 1,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: isDark ? ArchiveDesign.darkSurface : ArchiveDesign.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ArchiveDesign.panelRadius),
          side: BorderSide(color: scheme.outline, width: 0.7),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.black.withValues(alpha: 0.045),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: scheme.onSurface.withValues(alpha: 0.28),
            width: 1,
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.onSurface,
        contentTextStyle: TextStyle(color: scheme.surface, fontSize: 13),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ArchiveDesign.panelRadius),
        ),
      ),
    );
  }
}
