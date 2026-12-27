import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dodroide/core/i18n/app_localizations.dart';

Map<String, String> load(String code) {
  final raw = File('assets/i18n/$code.json').readAsStringSync();
  return (jsonDecode(raw) as Map<String, dynamic>)
      .map((k, v) => MapEntry(k, v.toString()));
}

void main() {
  final en = load('en');
  final bn = load('bn');

  group('W5 · both shipped languages are complete', () {
    test('Bengali is a supported locale', () {
      // Regression: supportedLocales was English-only and the delegate
      // hardcoded 'en', so selecting Bengali silently did nothing.
      expect(AppLocalizations.supportedCodes, containsAll(['en', 'bn']));
      expect(
        AppLocalizations.supportedLocales.map((l) => l.languageCode),
        containsAll(['en', 'bn']),
      );
    });

    test('every asset file declared in pubspec exists', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      for (final code in AppLocalizations.supportedCodes) {
        expect(
          pubspec.contains('assets/i18n/$code.json'),
          isTrue,
          reason: '$code.json must be declared in pubspec assets',
        );
        expect(File('assets/i18n/$code.json').existsSync(), isTrue);
      }
    });

    test('en and bn have exactly the same keys', () {
      expect(bn.keys.toSet().difference(en.keys.toSet()), isEmpty,
          reason: 'keys present in bn but missing from en');
      expect(en.keys.toSet().difference(bn.keys.toSet()), isEmpty,
          reason: 'keys present in en but missing from bn');
    });

    test('no value is empty in either language', () {
      for (final entry in {...en, ...bn}.entries) {
        expect(entry.value.trim(), isNotEmpty, reason: entry.key);
      }
    });

    test('Bengali is actually translated, not copied English', () {
      // A handful of keys are deliberately identical (brand, the loopback
      // address, the English label in the language picker).
      const sameOnPurpose = {
        'appName',
        'engineLocal',
        // The language picker shows each language in its own script, so both
        // files carry the same endonym.
        'settingsLanguageEnglish',
        'settingsLanguageBengali',
      };
      final untranslated = [
        for (final key in en.keys)
          if (!sameOnPurpose.contains(key) && en[key] == bn[key]) key,
      ];
      expect(
        untranslated,
        isEmpty,
        reason: 'these bn values are still the English string: $untranslated',
      );
    });

    test('Bengali values contain Bengali script', () {
      // Catches a file that parses but was filled with placeholders.
      final bengali = RegExp(r'[\u0980-\u09FF]');
      const latinOnly = {
        'appName',
        'engineLocal',
        'settingsLanguageEnglish',
      };
      var withScript = 0;
      for (final entry in bn.entries) {
        if (latinOnly.contains(entry.key)) continue;
        if (bengali.hasMatch(entry.value)) withScript++;
      }
      // Most strings mix in Latin product names, so require a strong majority
      // rather than every single one.
      expect(withScript, greaterThan((bn.length * 0.9).floor()));
    });
  });

  group('W5 · lookup behaviour', () {
    test('a known key resolves in each language', () {
      final enL10n = AppLocalizations(const Locale('en'), en);
      final bnL10n = AppLocalizations(const Locale('bn'), bn);
      expect(enL10n.t('navChat'), 'Chat');
      expect(bnL10n.t('navChat'), 'চ্যাট');
    });

    test('an unknown key falls back to the key itself', () {
      final l10n = AppLocalizations(const Locale('bn'), bn);
      expect(l10n.t('definitely_not_a_key'), 'definitely_not_a_key');
    });

    test('a key missing from a language falls back to English', () {
      final sparse = AppLocalizations(const Locale('bn'), const {});
      // navChat exists in the built-in English fallback map.
      expect(sparse.t('navChat'), 'Chat');
    });
  });
}
