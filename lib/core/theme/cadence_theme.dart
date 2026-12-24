import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'cadence_colors.dart';
import 'cadence_typography.dart';

class CadenceSpacing {
  const CadenceSpacing._();
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double gutterXs = 4;
  static const double gutterSm = 8;
  static const double gutterMd = 16;
  static const double gutterLg = 24;
  static const double gutterXl = 32;
  static const double pageMargin = 16;
  static const double touchTarget = 44;

  static const double radiusXs = 4;
  static const double radiusSm = 8;
  static const double radiusDefault = 8;
  static const double radiusMd = 12;
  static const double radiusLg = 16;
  static const double radiusFull = 9999;
}

class CadenceMotion {
  const CadenceMotion._();
  static const Duration stateChange = Duration(milliseconds: 100);
  static const Duration accordionToggle = Duration(milliseconds: 180);
  static const Duration surfaceEnter = Duration(milliseconds: 220);
  static const Curve standardCurve = Cubic(0.2, 0, 0, 1);
}

class CadenceTheme {
  const CadenceTheme._();

  static ThemeData dark() => _build(Brightness.dark, CadenceColors.dark);
  static ThemeData light() => _build(Brightness.light, CadenceColors.light);

  static ThemeData _build(Brightness brightness, CadenceColors c) {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: c.primary,
      onPrimary: c.onPrimary,
      primaryContainer: c.primaryContainer,
      onPrimaryContainer: c.onPrimaryContainer,
      secondary: c.secondary,
      onSecondary: c.onSecondary,
      secondaryContainer: c.secondaryContainer,
      onSecondaryContainer: c.onSecondaryContainer,
      error: c.error,
      onError: c.onError,
      errorContainer: c.errorContainer,
      onErrorContainer: c.onErrorContainer,
      surface: c.surface,
      onSurface: c.onSurface,
      onSurfaceVariant: c.onSurfaceVariant,
      outline: c.outline,
      outlineVariant: c.outlineVariant,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: c.surface,
      fontFamily: CadenceTypography.bodyFamily,
      textTheme: TextTheme(
        displayLarge: CadenceTypography.displayLg.copyWith(color: c.onSurface),
        headlineLarge: CadenceTypography.headlineLg.copyWith(
          color: c.onSurface,
        ),
        headlineMedium: CadenceTypography.headlineMd.copyWith(
          color: c.onSurface,
        ),
        titleLarge: CadenceTypography.titleLg.copyWith(color: c.onSurface),
        titleMedium: CadenceTypography.titleMd.copyWith(color: c.onSurface),
        titleSmall: CadenceTypography.titleSm.copyWith(color: c.onSurface),
        bodyMedium: CadenceTypography.bodyMd.copyWith(color: c.onSurface),
        bodySmall: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
        labelLarge: CadenceTypography.labelLg.copyWith(color: c.onSurface),
        labelSmall: CadenceTypography.labelSm.copyWith(
          color: c.onSurfaceVariant,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: c.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
          side: BorderSide(color: c.outlineVariant, width: 1),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: c.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surfaceContainerLowest,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
        hintStyle: CadenceTypography.bodyMd.copyWith(
          color: c.onSurfaceVariant,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
          borderSide: BorderSide(color: c.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
          borderSide: BorderSide(color: c.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
          borderSide: BorderSide(color: c.accent, width: 1.5),
        ),
      ),
      extensions: [c],
    );
  }
}

extension CadenceThemeContext on BuildContext {
  CadenceColors get cadence =>
      Theme.of(this).extension<CadenceColors>() ?? CadenceColors.dark;
}

final themeModeProvider = StateProvider<ThemeMode>((ref) => ThemeMode.dark);
