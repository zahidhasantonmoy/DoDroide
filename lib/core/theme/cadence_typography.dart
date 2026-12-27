import 'package:flutter/material.dart';

/// DoDroide Dark Design System typography tokens.
///
/// Pairs `RedHatText` for crisp UI headings and navigation titles,
/// `InstrumentSans` for dense conversational body copy, and
/// `SplineSansMono` for file paths, git branches, diffs, and terminal output.
class CadenceTypography {
  const CadenceTypography._();

  static const String headlineFamily = 'RedHatText';
  static const String bodyFamily = 'InstrumentSans';
  static const String monoFamily = 'SplineSansMono';

  /// Every bundled face is Latin-only, so any non-Latin script (Bengali
  /// first) has to resolve through the platform. Naming the Noto families
  /// explicitly keeps Bengali on a real typeface instead of relying on
  /// whatever the device happens to pick, which is what made the app
  /// English-only in practice.
  static const List<String> scriptFallback = [
    'Noto Sans Bengali',
    'Noto Serif Bengali',
    'Noto Sans',
    'Roboto',
  ];

  static const TextStyle displayLg = TextStyle(
    fontFamily: headlineFamily,
    fontFamilyFallback: scriptFallback,
    fontSize: 36,
    fontWeight: FontWeight.w700,
    height: 42 / 36,
    letterSpacing: -0.5,
  );

  static const TextStyle displayLgMobile = TextStyle(
    fontFamily: headlineFamily,
    fontFamilyFallback: scriptFallback,
    fontSize: 28,
    fontWeight: FontWeight.w700,
    height: 34 / 28,
    letterSpacing: -0.25,
  );

  static const TextStyle headlineLg = TextStyle(
    fontFamily: headlineFamily,
    fontFamilyFallback: scriptFallback,
    fontSize: 24,
    fontWeight: FontWeight.w700,
    height: 30 / 24,
    letterSpacing: -0.25,
  );

  static const TextStyle headlineMd = TextStyle(
    fontFamily: headlineFamily,
    fontFamilyFallback: scriptFallback,
    fontSize: 20,
    fontWeight: FontWeight.w600,
    height: 26 / 20,
    letterSpacing: -0.2,
  );

  static const TextStyle titleLg = TextStyle(
    fontFamily: headlineFamily,
    fontFamilyFallback: scriptFallback,
    fontSize: 16,
    fontWeight: FontWeight.w600,
    height: 22 / 16,
    letterSpacing: 0,
  );

  static const TextStyle titleMd = TextStyle(
    fontFamily: headlineFamily,
    fontFamilyFallback: scriptFallback,
    fontSize: 16,
    fontWeight: FontWeight.w600,
    height: 22 / 16,
    letterSpacing: 0,
  );

  static const TextStyle titleSm = TextStyle(
    fontFamily: headlineFamily,
    fontFamilyFallback: scriptFallback,
    fontSize: 14,
    fontWeight: FontWeight.w600,
    height: 20 / 14,
    letterSpacing: 0,
  );

  static const TextStyle bodyMd = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: scriptFallback,
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 21 / 14,
    letterSpacing: 0,
  );

  static const TextStyle bodySm = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: scriptFallback,
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 18 / 12,
    letterSpacing: 0.1,
  );

  static const TextStyle labelLg = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: scriptFallback,
    fontSize: 14,
    fontWeight: FontWeight.w600,
    height: 20 / 14,
    letterSpacing: 0.1,
  );

  static const TextStyle labelSm = TextStyle(
    fontFamily: bodyFamily,
    fontFamilyFallback: scriptFallback,
    fontSize: 12,
    fontWeight: FontWeight.w600,
    height: 16 / 12,
    letterSpacing: 0.3,
  );

  static const TextStyle monoMd = TextStyle(
    fontFamily: monoFamily,
    fontFamilyFallback: scriptFallback,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 20 / 13,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle monoSm = TextStyle(
    fontFamily: monoFamily,
    fontFamilyFallback: scriptFallback,
    fontSize: 12,
    fontWeight: FontWeight.w500,
    height: 16 / 12,
    fontFeatures: [FontFeature.tabularFigures()],
  );
}
