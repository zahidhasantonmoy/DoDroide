import 'package:flutter/material.dart';

class CadenceTypography {
  const CadenceTypography._();

  static const String headlineFamily = 'AlbertSans';
  static const String bodyFamily = 'Commissioner';
  static const String monoFamily = 'SplineSansMono';

  static const TextStyle headlineLg = TextStyle(
    fontFamily: headlineFamily,
    fontSize: 24,
    fontWeight: FontWeight.w600,
    height: 30 / 24,
    letterSpacing: -0.25,
  );

  static const TextStyle headlineMd = TextStyle(
    fontFamily: headlineFamily,
    fontSize: 20,
    fontWeight: FontWeight.w600,
    height: 26 / 20,
    letterSpacing: -0.15,
  );

  static const TextStyle titleLg = TextStyle(
    fontFamily: headlineFamily,
    fontSize: 16,
    fontWeight: FontWeight.w600,
    height: 22 / 16,
  );

  static const TextStyle titleMd = TextStyle(
    fontFamily: bodyFamily,
    fontSize: 14,
    fontWeight: FontWeight.w600,
    height: 20 / 14,
  );

  static const TextStyle bodyMd = TextStyle(
    fontFamily: bodyFamily,
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 21 / 14,
  );

  static const TextStyle bodySm = TextStyle(
    fontFamily: bodyFamily,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 19 / 13,
    letterSpacing: 0.1,
  );

  static const TextStyle labelLg = TextStyle(
    fontFamily: bodyFamily,
    fontSize: 14,
    fontWeight: FontWeight.w500,
    height: 18 / 14,
    letterSpacing: 0.1,
  );

  static const TextStyle labelSm = TextStyle(
    fontFamily: bodyFamily,
    fontSize: 12,
    fontWeight: FontWeight.w500,
    height: 16 / 12,
    letterSpacing: 0.2,
  );

  static const TextStyle monoMd = TextStyle(
    fontFamily: monoFamily,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 20 / 13,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle monoSm = TextStyle(
    fontFamily: monoFamily,
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 18 / 12,
    fontFeatures: [FontFeature.tabularFigures()],
  );
}
