import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:dodroide/features/config/config_models.dart';
import 'package:dodroide/features/config/config_repository.dart';

/// Guards against the failure mode this workstream fixed: a key shipped in
/// `ConfigDefaults.appConfig()` that reads as enabled while no code consumes
/// it, so the config promises behaviour the app never performs.
void main() {
  final app = ConfigDefaults.appConfig();

  group('W4 · every shipped config key has a consumer', () {
    /// Source files that may legitimately only *declare* a key.
    const declarationOnly = {
      'lib/features/config/config_models.dart',
    };

    late List<File> sources;

    setUpAll(() {
      sources = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .where(
            (f) => !declarationOnly.contains(f.path.replaceAll(r'\', '/')),
          )
          .toList();
      expect(sources, isNotEmpty, reason: 'lib/ should contain Dart sources');
    });

    bool isReadSomewhere(String key) =>
        sources.any((f) => f.readAsStringSync().contains(key));

    /// `sendTelemetry` has no consumer on purpose: the app ships no telemetry
    /// sink at all, so the flag is honoured by absence. The two tests below
    /// hold that true, and the moment a sink appears they fail.
    /// `configFile` names which file a section lives in. It is structural
    /// metadata about the config layout, not behaviour the engine performs.
    const exemptStructural = {'configFile'};

    const exemptByAbsence = {'sendTelemetry', ...exemptStructural};

    // Every nested section of config.json, not a hand-picked few. The first
    // version of this test listed four sections, which is why a whole dead
    // `editor` section and three dead router keys survived it.
    final configSections = app.entries
        .where((e) => e.value is Map)
        .map((e) => e.key)
        .toList();

    test('the sweep covers every nested section of config.json', () {
      expect(configSections, contains('guard'));
      expect(configSections, contains('editor'));
      expect(configSections.length, greaterThanOrEqualTo(4));
    });

    // router.json and permissions.json ship defaults too, and were outside
    // the original sweep entirely. That is how planningModel, fallbackOrder
    // and limits.maxRetries stayed dead without failing a test.
    final otherFiles = <String, Map<String, dynamic>>{
      'router.json': ConfigDefaults.routerConfig(),
      'permissions.json': ConfigDefaults.permissionsConfig(),
    };

    otherFiles.forEach((fileName, defaults) {
      test('$fileName keys are read outside the defaults map', () {
        final dead = <String>[];
        void sweep(Map<String, dynamic> map, String prefix) {
          for (final entry in map.entries) {
            final key = entry.key;
            if (exemptByAbsence.contains(key)) continue;
            if (entry.value is Map) {
              sweep(
                (entry.value as Map).cast<String, dynamic>(),
                '$prefix$key.',
              );
              continue;
            }
            if (!isReadSomewhere(key)) dead.add('$prefix$key');
          }
        }

        sweep(defaults, '');
        expect(
          dead,
          isEmpty,
          reason:
              'These $fileName keys ship as defaults but nothing reads them: '
              '$dead',
        );
      });
    });

    for (final section in configSections) {
      test('config.json · $section keys are read outside the defaults map', () {
        final map = (app[section] as Map).cast<String, dynamic>();
        expect(map, isNotEmpty);
        final dead = [
          for (final key in map.keys)
            if (!exemptByAbsence.contains(key) && !isReadSomewhere(key)) key,
        ];
        expect(
          dead,
          isEmpty,
          reason:
              'These $section keys ship as defaults but nothing reads them, so '
              'the config claims behaviour the app does not perform: $dead',
        );
      });
    }
  });

  group('W4 · the guard defaults say what the engine enforces', () {
    test('guard section keeps its three enforced keys', () {
      final guard = (app['guard'] as Map).cast<String, dynamic>();
      expect(guard['secretScan'], isTrue);
      expect(guard['redactSecretsInChat'], isTrue);
      expect(guard['blockedPaths'], isA<List<dynamic>>());
      expect(guard['blockedPaths'], contains('.env'));
    });
  });

  group('W4 · privacy.sendTelemetry is true by absence', () {
    test('defaults to false', () {
      expect((app['privacy'] as Map)['sendTelemetry'], isFalse);
    });

    test('no analytics SDK is on the dependency list', () {
      // A sink would most likely arrive as a package, so check the manifest
      // rather than grepping prose: `browser_scripts.dart` legitimately talks
      // about intercepting a *page's* telemetry for the Captured APIs panel,
      // which is a feature, not an outbound sink of ours.
      final pubspec = File('pubspec.yaml').readAsStringSync();
      for (final sdk in [
        'firebase_analytics',
        'firebase_crashlytics',
        'sentry',
        'amplitude',
        'mixpanel',
        'posthog',
        'segment',
        'datadog',
      ]) {
        expect(
          pubspec.contains(sdk),
          isFalse,
          reason:
              'privacy.sendTelemetry is a dead flag unless $sdk gates on it',
        );
      }
    });

    test('the crash reporter has no network import', () {
      final reporter = File(
        'lib/core/logging/crash_reporter.dart',
      ).readAsStringSync();
      expect(reporter, isNot(contains('package:http')));
      expect(reporter, isNot(contains('dart:io.*HttpClient')));
    });
  });

  group('W4 · notification and sync prefs parse the shipped defaults', () {
    test('NotificationPrefs mirrors background', () {
      final prefs = NotificationPrefs.fromConfig(
        (app['background'] as Map).cast<String, dynamic>(),
      );
      expect(prefs.notifyOnDone, isTrue);
      expect(prefs.notifyOnApproval, isTrue);
    });

    test('NotificationPrefs falls back to on when the section is missing', () {
      final prefs = NotificationPrefs.fromConfig(null);
      expect(prefs.notifyOnDone, isTrue);
      expect(prefs.notifyOnApproval, isTrue);
    });

    test('NotificationPrefs honours an explicit false', () {
      final prefs = NotificationPrefs.fromConfig(const {
        'notifyOnDone': false,
        'notifyOnApproval': false,
      });
      expect(prefs.notifyOnDone, isFalse);
      expect(prefs.notifyOnApproval, isFalse);
    });

    test('SyncPrefs mirrors sync and stays opt-in by default', () {
      final prefs = SyncPrefs.fromConfig(
        (app['sync'] as Map).cast<String, dynamic>(),
      );
      // Auto-push rewrites a remote; it must never default to on.
      expect(prefs.autoPullOnOpen, isFalse);
      expect(prefs.autoPushOnFinish, isFalse);
      expect(prefs.deviceName, 'phone');
    });

    test('SyncPrefs honours an explicit true', () {
      final prefs = SyncPrefs.fromConfig(const {
        'autoPullOnOpen': true,
        'autoPushOnFinish': true,
        'deviceName': 'tablet',
      });
      expect(prefs.autoPullOnOpen, isTrue);
      expect(prefs.autoPushOnFinish, isTrue);
      expect(prefs.deviceName, 'tablet');
    });
  });
}
