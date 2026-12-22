import 'package:flutter/material.dart';

/// Cadence Design System flat tonal color tokens (dark-first + light mode).
@immutable
class CadenceColors extends ThemeExtension<CadenceColors> {
  const CadenceColors({
    required this.primary,
    required this.onPrimary,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.secondary,
    required this.onSecondary,
    required this.secondaryContainer,
    required this.onSecondaryContainer,
    required this.error,
    required this.onError,
    required this.errorContainer,
    required this.onErrorContainer,
    required this.warning,
    required this.onWarning,
    required this.warningContainer,
    required this.onWarningContainer,
    required this.success,
    required this.onSuccess,
    required this.successContainer,
    required this.onSuccessContainer,
    required this.surface,
    required this.surfaceContainerLow,
    required this.surfaceContainer,
    required this.surfaceContainerHigh,
    required this.surfaceContainerHighest,
    required this.onSurface,
    required this.onSurfaceVariant,
    required this.outline,
    required this.outlineVariant,
  });

  final Color primary;
  final Color onPrimary;
  final Color primaryContainer;
  final Color onPrimaryContainer;
  final Color secondary;
  final Color onSecondary;
  final Color secondaryContainer;
  final Color onSecondaryContainer;
  final Color error;
  final Color onError;
  final Color errorContainer;
  final Color onErrorContainer;
  final Color warning;
  final Color onWarning;
  final Color warningContainer;
  final Color onWarningContainer;
  final Color success;
  final Color onSuccess;
  final Color successContainer;
  final Color onSuccessContainer;
  final Color surface;
  final Color surfaceContainerLow;
  final Color surfaceContainer;
  final Color surfaceContainerHigh;
  final Color surfaceContainerHighest;
  final Color onSurface;
  final Color onSurfaceVariant;
  final Color outline;
  final Color outlineVariant;

  static const dark = CadenceColors(
    primary: Color(0xFF9CD1C8),
    onPrimary: Color(0xFF0F4842),
    primaryContainer: Color(0xFF275B54),
    onPrimaryContainer: Color(0xFFB8EEE5),
    secondary: Color(0xFFB1CCC7),
    onSecondary: Color(0xFF2C4541),
    secondaryContainer: Color(0xFF27403C),
    onSecondaryContainer: Color(0xFFA9C5C0),
    error: Color(0xFFFF7165),
    onError: Color(0xFF4A0003),
    errorContainer: Color(0xFFBB0112),
    onErrorContainer: Color(0xFFFFC8C1),
    warning: Color(0xFFFFB77D),
    onWarning: Color(0xFF4D2600),
    warningContainer: Color(0xFF6E3900),
    onWarningContainer: Color(0xFFFFDCC3),
    success: Color(0xFF62DF7D),
    onSuccess: Color(0xFF003914),
    successContainer: Color(0xFF005320),
    onSuccessContainer: Color(0xFF7FFC97),
    surface: Color(0xFF0D0E0F),
    surfaceContainerLow: Color(0xFF121414),
    surfaceContainer: Color(0xFF181A1A),
    surfaceContainerHigh: Color(0xFF1E2020),
    surfaceContainerHighest: Color(0xFF242627),
    onSurface: Color(0xFFE5E5E6),
    onSurfaceVariant: Color(0xFFAAABAB),
    outline: Color(0xFF747676),
    outlineVariant: Color(0xFF464849),
  );

  static const light = CadenceColors(
    primary: Color(0xFF1E6A62),
    onPrimary: Color(0xFFE2FFF9),
    primaryContainer: Color(0xFFA9F0E5),
    onPrimaryContainer: Color(0xFF065C54),
    secondary: Color(0xFF4B6460),
    onSecondary: Color(0xFFE3FFF9),
    secondaryContainer: Color(0xFFCCE8E3),
    onSecondaryContainer: Color(0xFF3D5653),
    error: Color(0xFFC00815),
    onError: Color(0xFFFFF7F6),
    errorContainer: Color(0xFFFA3D38),
    onErrorContainer: Color(0xFF480002),
    warning: Color(0xFF904D00),
    onWarning: Color(0xFFFFFFFF),
    warningContainer: Color(0xFFFFDCC3),
    onWarningContainer: Color(0xFF2F1500),
    success: Color(0xFF006E2D),
    onSuccess: Color(0xFFFFFFFF),
    successContainer: Color(0xFF7FFC97),
    onSuccessContainer: Color(0xFF002109),
    surface: Color(0xFFFBF9F9),
    surfaceContainerLow: Color(0xFFF4F3F3),
    surfaceContainer: Color(0xFFEEEEEE),
    surfaceContainerHigh: Color(0xFFE8E8E8),
    surfaceContainerHighest: Color(0xFFE2E2E3),
    onSurface: Color(0xFF313333),
    onSurfaceVariant: Color(0xFF5D5F60),
    outline: Color(0xFF797B7B),
    outlineVariant: Color(0xFFB1B2B2),
  );

  @override
  CadenceColors copyWith({
    Color? primary,
    Color? onPrimary,
    Color? primaryContainer,
    Color? onPrimaryContainer,
    Color? secondary,
    Color? onSecondary,
    Color? secondaryContainer,
    Color? onSecondaryContainer,
    Color? error,
    Color? onError,
    Color? errorContainer,
    Color? onErrorContainer,
    Color? warning,
    Color? onWarning,
    Color? warningContainer,
    Color? onWarningContainer,
    Color? success,
    Color? onSuccess,
    Color? successContainer,
    Color? onSuccessContainer,
    Color? surface,
    Color? surfaceContainerLow,
    Color? surfaceContainer,
    Color? surfaceContainerHigh,
    Color? surfaceContainerHighest,
    Color? onSurface,
    Color? onSurfaceVariant,
    Color? outline,
    Color? outlineVariant,
  }) {
    return CadenceColors(
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      primaryContainer: primaryContainer ?? this.primaryContainer,
      onPrimaryContainer: onPrimaryContainer ?? this.onPrimaryContainer,
      secondary: secondary ?? this.secondary,
      onSecondary: onSecondary ?? this.onSecondary,
      secondaryContainer: secondaryContainer ?? this.secondaryContainer,
      onSecondaryContainer: onSecondaryContainer ?? this.onSecondaryContainer,
      error: error ?? this.error,
      onError: onError ?? this.onError,
      errorContainer: errorContainer ?? this.errorContainer,
      onErrorContainer: onErrorContainer ?? this.onErrorContainer,
      warning: warning ?? this.warning,
      onWarning: onWarning ?? this.onWarning,
      warningContainer: warningContainer ?? this.warningContainer,
      onWarningContainer: onWarningContainer ?? this.onWarningContainer,
      success: success ?? this.success,
      onSuccess: onSuccess ?? this.onSuccess,
      successContainer: successContainer ?? this.successContainer,
      onSuccessContainer: onSuccessContainer ?? this.onSuccessContainer,
      surface: surface ?? this.surface,
      surfaceContainerLow: surfaceContainerLow ?? this.surfaceContainerLow,
      surfaceContainer: surfaceContainer ?? this.surfaceContainer,
      surfaceContainerHigh: surfaceContainerHigh ?? this.surfaceContainerHigh,
      surfaceContainerHighest:
          surfaceContainerHighest ?? this.surfaceContainerHighest,
      onSurface: onSurface ?? this.onSurface,
      onSurfaceVariant: onSurfaceVariant ?? this.onSurfaceVariant,
      outline: outline ?? this.outline,
      outlineVariant: outlineVariant ?? this.outlineVariant,
    );
  }

  @override
  CadenceColors lerp(ThemeExtension<CadenceColors>? other, double t) {
    if (other is! CadenceColors) return this;
    return CadenceColors(
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      primaryContainer: Color.lerp(
        primaryContainer,
        other.primaryContainer,
        t,
      )!,
      onPrimaryContainer: Color.lerp(
        onPrimaryContainer,
        other.onPrimaryContainer,
        t,
      )!,
      secondary: Color.lerp(secondary, other.secondary, t)!,
      onSecondary: Color.lerp(onSecondary, other.onSecondary, t)!,
      secondaryContainer: Color.lerp(
        secondaryContainer,
        other.secondaryContainer,
        t,
      )!,
      onSecondaryContainer: Color.lerp(
        onSecondaryContainer,
        other.onSecondaryContainer,
        t,
      )!,
      error: Color.lerp(error, other.error, t)!,
      onError: Color.lerp(onError, other.onError, t)!,
      errorContainer: Color.lerp(errorContainer, other.errorContainer, t)!,
      onErrorContainer: Color.lerp(
        onErrorContainer,
        other.onErrorContainer,
        t,
      )!,
      warning: Color.lerp(warning, other.warning, t)!,
      onWarning: Color.lerp(onWarning, other.onWarning, t)!,
      warningContainer: Color.lerp(
        warningContainer,
        other.warningContainer,
        t,
      )!,
      onWarningContainer: Color.lerp(
        onWarningContainer,
        other.onWarningContainer,
        t,
      )!,
      success: Color.lerp(success, other.success, t)!,
      onSuccess: Color.lerp(onSuccess, other.onSuccess, t)!,
      successContainer: Color.lerp(
        successContainer,
        other.successContainer,
        t,
      )!,
      onSuccessContainer: Color.lerp(
        onSuccessContainer,
        other.onSuccessContainer,
        t,
      )!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceContainerLow: Color.lerp(
        surfaceContainerLow,
        other.surfaceContainerLow,
        t,
      )!,
      surfaceContainer: Color.lerp(
        surfaceContainer,
        other.surfaceContainer,
        t,
      )!,
      surfaceContainerHigh: Color.lerp(
        surfaceContainerHigh,
        other.surfaceContainerHigh,
        t,
      )!,
      surfaceContainerHighest: Color.lerp(
        surfaceContainerHighest,
        other.surfaceContainerHighest,
        t,
      )!,
      onSurface: Color.lerp(onSurface, other.onSurface, t)!,
      onSurfaceVariant: Color.lerp(
        onSurfaceVariant,
        other.onSurfaceVariant,
        t,
      )!,
      outline: Color.lerp(outline, other.outline, t)!,
      outlineVariant: Color.lerp(outlineVariant, other.outlineVariant, t)!,
    );
  }
}
