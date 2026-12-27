import 'package:flutter/material.dart';

/// DoDroide Dark Design System flat tonal color tokens (dark-first + light mode).
///
/// Deep near-black developer surfaces (`#0D1117` canvas, `#090C10` code/terminal
/// wells) paired with Electric Indigo (`#4F46E5` / `#6366F1`), strict semantic
/// status colors (green/amber/red), and dedicated agent mode tokens
/// (Plan blue, Ask cyan, Build electric indigo).
@immutable
class CadenceColors extends ThemeExtension<CadenceColors> {
  const CadenceColors({
    required this.primary,
    required this.onPrimary,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    this.accent = const Color(0xFF6366F1),
    this.onAccent = const Color(0xFF070707),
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
    this.surfaceContainerLowest = const Color(0xFF090C10),
    required this.surfaceContainerLow,
    required this.surfaceContainer,
    required this.surfaceContainerHigh,
    required this.surfaceContainerHighest,
    required this.onSurface,
    required this.onSurfaceVariant,
    required this.outline,
    required this.outlineVariant,
    this.modePlan = const Color(0xFF1F6FEB),
    this.onModePlan = const Color(0xFFFFFFFF),
    this.modePlanContainer = const Color(0xFF12263F),
    this.onModePlanContainer = const Color(0xFF79C0FF),
    this.modeAsk = const Color(0xFF0891B2),
    this.onModeAsk = const Color(0xFF1E1E1E),
    this.modeAskContainer = const Color(0xFF0E2D35),
    this.onModeAskContainer = const Color(0xFF67E8F9),
    this.modeBuild = const Color(0xFF4F46E5),
    this.onModeBuild = const Color(0xFFFFFFFF),
    this.modeBuildContainer = const Color(0xFF1E1B4B),
    this.onModeBuildContainer = const Color(0xFFC7D2FE),
    this.modeGoal = const Color(0xFF7C3AED),
    this.onModeGoal = const Color(0xFFFFFFFF),
    this.modeGoalContainer = const Color(0xFF2E1065),
    this.onModeGoalContainer = const Color(0xFFDDD6FE),
  });

  final Color primary;
  final Color onPrimary;
  final Color primaryContainer;
  final Color onPrimaryContainer;
  final Color accent;
  final Color onAccent;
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
  final Color surfaceContainerLowest;
  final Color surfaceContainerLow;
  final Color surfaceContainer;
  final Color surfaceContainerHigh;
  final Color surfaceContainerHighest;
  final Color onSurface;
  final Color onSurfaceVariant;
  final Color outline;
  final Color outlineVariant;

  // Agent Mode semantic tokens (Plan / Ask / Build)
  final Color modePlan;
  final Color onModePlan;
  final Color modePlanContainer;
  final Color onModePlanContainer;
  final Color modeAsk;
  final Color onModeAsk;
  final Color modeAskContainer;
  final Color onModeAskContainer;
  final Color modeBuild;
  final Color onModeBuild;
  final Color modeBuildContainer;
  final Color onModeBuildContainer;
  final Color modeGoal;
  final Color onModeGoal;
  final Color modeGoalContainer;
  final Color onModeGoalContainer;

  static const dark = CadenceColors(
    primary: Color(0xFF4F46E5),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFF312E81),
    onPrimaryContainer: Color(0xFFE0E7FF),
    accent: Color(0xFF6366F1),
    onAccent: Color(0xFF070707),
    secondary: Color(0xFF21262D),
    onSecondary: Color(0xFFE6EDF3),
    secondaryContainer: Color(0xFF30363D),
    onSecondaryContainer: Color(0xFFC9D1D9),
    surface: Color(0xFF0D1117),
    surfaceContainerLowest: Color(0xFF090C10),
    surfaceContainerLow: Color(0xFF161B22),
    surfaceContainer: Color(0xFF1C2128),
    surfaceContainerHigh: Color(0xFF22272E),
    surfaceContainerHighest: Color(0xFF2D333B),
    onSurface: Color(0xFFE6EDF3),
    onSurfaceVariant: Color(0xFF8B949E),
    outline: Color(0xFF6E7681),
    outlineVariant: Color(0xFF30363D),
    success: Color(0xFF238636),
    onSuccess: Color(0xFFFFFFFF),
    successContainer: Color(0xFF122D1E),
    onSuccessContainer: Color(0xFF56D364),
    warning: Color(0xFF9E6A03),
    onWarning: Color(0xFFFFFFFF),
    warningContainer: Color(0xFF2E2208),
    onWarningContainer: Color(0xFFF2CC60),
    error: Color(0xFFDA3633),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFF3B1416),
    onErrorContainer: Color(0xFFFFA198),
    modePlan: Color(0xFF1F6FEB),
    onModePlan: Color(0xFFFFFFFF),
    modePlanContainer: Color(0xFF12263F),
    onModePlanContainer: Color(0xFF79C0FF),
    modeAsk: Color(0xFF0891B2),
    onModeAsk: Color(0xFF1E1E1E),
    modeAskContainer: Color(0xFF0E2D35),
    onModeAskContainer: Color(0xFF67E8F9),
    modeBuild: Color(0xFF4F46E5),
    onModeBuild: Color(0xFFFFFFFF),
    modeBuildContainer: Color(0xFF1E1B4B),
    onModeBuildContainer: Color(0xFFC7D2FE),
    modeGoal: Color(0xFF7C3AED),
    onModeGoal: Color(0xFFFFFFFF),
    modeGoalContainer: Color(0xFF2E1065),
    onModeGoalContainer: Color(0xFFDDD6FE),
  );

  static const light = CadenceColors(
    primary: Color(0xFF4F46E5),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFE0E7FF),
    onPrimaryContainer: Color(0xFF312E81),
    accent: Color(0xFF4338CA),
    onAccent: Color(0xFFFFFFFF),
    secondary: Color(0xFFEAECEF),
    onSecondary: Color(0xFF1F2328),
    secondaryContainer: Color(0xFFD8DEE4),
    onSecondaryContainer: Color(0xFF424A53),
    surface: Color(0xFFF6F8FA),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFFFFFFF),
    surfaceContainer: Color(0xFFF0F3F6),
    surfaceContainerHigh: Color(0xFFEAECEF),
    surfaceContainerHighest: Color(0xFFD8DEE4),
    onSurface: Color(0xFF1F2328),
    onSurfaceVariant: Color(0xFF57606A),
    outline: Color(0xFF8C959F),
    outlineVariant: Color(0xFFD0D7DE),
    success: Color(0xFF1A7F37),
    onSuccess: Color(0xFFFFFFFF),
    successContainer: Color(0xFFDAFBE1),
    onSuccessContainer: Color(0xFF116329),
    warning: Color(0xFF9A6700),
    onWarning: Color(0xFFFFFFFF),
    warningContainer: Color(0xFFFFF8C5),
    onWarningContainer: Color(0xFF7D4E00),
    error: Color(0xFFCF222E),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFEBE9),
    onErrorContainer: Color(0xFFA40E26),
    modePlan: Color(0xFF0969DA),
    onModePlan: Color(0xFFFFFFFF),
    modePlanContainer: Color(0xFFDDF4FF),
    onModePlanContainer: Color(0xFF0550AE),
    modeAsk: Color(0xFF0E7490),
    onModeAsk: Color(0xFFFFFFFF),
    modeAskContainer: Color(0xFFCFFAFE),
    onModeAskContainer: Color(0xFF155E75),
    modeBuild: Color(0xFF4F46E5),
    onModeBuild: Color(0xFFFFFFFF),
    modeBuildContainer: Color(0xFFE0E7FF),
    onModeBuildContainer: Color(0xFF312E81),
    modeGoal: Color(0xFF7C3AED),
    onModeGoal: Color(0xFFFFFFFF),
    modeGoalContainer: Color(0xFFEDE9FE),
    onModeGoalContainer: Color(0xFF4C1D95),
  );

  @override
  CadenceColors copyWith({
    Color? primary,
    Color? onPrimary,
    Color? primaryContainer,
    Color? onPrimaryContainer,
    Color? accent,
    Color? onAccent,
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
    Color? surfaceContainerLowest,
    Color? surfaceContainerLow,
    Color? surfaceContainer,
    Color? surfaceContainerHigh,
    Color? surfaceContainerHighest,
    Color? onSurface,
    Color? onSurfaceVariant,
    Color? outline,
    Color? outlineVariant,
    Color? modePlan,
    Color? onModePlan,
    Color? modePlanContainer,
    Color? onModePlanContainer,
    Color? modeAsk,
    Color? onModeAsk,
    Color? modeAskContainer,
    Color? onModeAskContainer,
    Color? modeBuild,
    Color? onModeBuild,
    Color? modeBuildContainer,
    Color? onModeBuildContainer,
    Color? modeGoal,
    Color? onModeGoal,
    Color? modeGoalContainer,
    Color? onModeGoalContainer,
  }) {
    return CadenceColors(
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      primaryContainer: primaryContainer ?? this.primaryContainer,
      onPrimaryContainer: onPrimaryContainer ?? this.onPrimaryContainer,
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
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
      surfaceContainerLowest:
          surfaceContainerLowest ?? this.surfaceContainerLowest,
      surfaceContainerLow: surfaceContainerLow ?? this.surfaceContainerLow,
      surfaceContainer: surfaceContainer ?? this.surfaceContainer,
      surfaceContainerHigh: surfaceContainerHigh ?? this.surfaceContainerHigh,
      surfaceContainerHighest:
          surfaceContainerHighest ?? this.surfaceContainerHighest,
      onSurface: onSurface ?? this.onSurface,
      onSurfaceVariant: onSurfaceVariant ?? this.onSurfaceVariant,
      outline: outline ?? this.outline,
      outlineVariant: outlineVariant ?? this.outlineVariant,
      modePlan: modePlan ?? this.modePlan,
      onModePlan: onModePlan ?? this.onModePlan,
      modePlanContainer: modePlanContainer ?? this.modePlanContainer,
      onModePlanContainer: onModePlanContainer ?? this.onModePlanContainer,
      modeAsk: modeAsk ?? this.modeAsk,
      onModeAsk: onModeAsk ?? this.onModeAsk,
      modeAskContainer: modeAskContainer ?? this.modeAskContainer,
      onModeAskContainer: onModeAskContainer ?? this.onModeAskContainer,
      modeBuild: modeBuild ?? this.modeBuild,
      onModeBuild: onModeBuild ?? this.onModeBuild,
      modeBuildContainer: modeBuildContainer ?? this.modeBuildContainer,
      onModeBuildContainer: onModeBuildContainer ?? this.onModeBuildContainer,
      modeGoal: modeGoal ?? this.modeGoal,
      onModeGoal: onModeGoal ?? this.onModeGoal,
      modeGoalContainer: modeGoalContainer ?? this.modeGoalContainer,
      onModeGoalContainer: onModeGoalContainer ?? this.onModeGoalContainer,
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
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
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
      surfaceContainerLowest: Color.lerp(
        surfaceContainerLowest,
        other.surfaceContainerLowest,
        t,
      )!,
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
      modePlan: Color.lerp(modePlan, other.modePlan, t)!,
      onModePlan: Color.lerp(onModePlan, other.onModePlan, t)!,
      modePlanContainer: Color.lerp(
        modePlanContainer,
        other.modePlanContainer,
        t,
      )!,
      onModePlanContainer: Color.lerp(
        onModePlanContainer,
        other.onModePlanContainer,
        t,
      )!,
      modeAsk: Color.lerp(modeAsk, other.modeAsk, t)!,
      onModeAsk: Color.lerp(onModeAsk, other.onModeAsk, t)!,
      modeAskContainer: Color.lerp(
        modeAskContainer,
        other.modeAskContainer,
        t,
      )!,
      onModeAskContainer: Color.lerp(
        onModeAskContainer,
        other.onModeAskContainer,
        t,
      )!,
      modeBuild: Color.lerp(modeBuild, other.modeBuild, t)!,
      onModeBuild: Color.lerp(onModeBuild, other.onModeBuild, t)!,
      modeBuildContainer: Color.lerp(
        modeBuildContainer,
        other.modeBuildContainer,
        t,
      )!,
      onModeBuildContainer: Color.lerp(
        onModeBuildContainer,
        other.onModeBuildContainer,
        t,
      )!,
      modeGoal: Color.lerp(modeGoal, other.modeGoal, t)!,
      onModeGoal: Color.lerp(onModeGoal, other.onModeGoal, t)!,
      modeGoalContainer: Color.lerp(
        modeGoalContainer,
        other.modeGoalContainer,
        t,
      )!,
      onModeGoalContainer: Color.lerp(
        onModeGoalContainer,
        other.onModeGoalContainer,
        t,
      )!,
    );
  }
}
