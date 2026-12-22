import 'dart:io';
import 'package:dodroide/core/errors/app_error.dart';
import 'package:dodroide/core/errors/error_alert_center.dart';
import 'package:dodroide/core/performance/low_ram_profile.dart';
import 'package:dodroide/core/security/secure_key_store.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/features/browser/browser_controller.dart';
import 'package:dodroide/features/setup/app_lock_screen.dart';
import 'package:dodroide/features/setup/health_check_screen.dart';
import 'package:dodroide/features/setup/health_check_service.dart';
import 'package:dodroide/features/setup/setup_wizard_screen.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:dodroide/features/terminal/terminal_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

class _FakeEngine extends EngineController {
  @override
  Future<EngineState> build() async => const EngineState(
    health: EngineHealth.healthy,
    port: 4096,
    authToken: 'test-token',
    ignoringBatteryOpt: true,
  );
}

class _FakeStorage extends StorageController {
  @override
  Future<StorageSettingsState> build() async => const StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: '/tmp/dodroide',
    freeSpaceBytes: 512 * 1024 * 1024,
  );
}

class _FakeHealth extends HealthCheckController {
  _FakeHealth(this._report);
  final HealthCheckReport _report;

  @override
  Future<HealthCheckReport> build() async => _report;
}

void main() {
  group('Static Security & Play Compliance Audit', () {
    test('AndroidManifest enforces hardened security flags', () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();

      expect(manifest, contains('android:allowBackup="false"'));
      expect(manifest, contains('android:extractNativeLibs="true"'));
      expect(
        manifest,
        contains(
          'android:networkSecurityConfig="@xml/network_security_config"',
        ),
      );
      expect(
        manifest,
        contains('android:name=".service.EngineForegroundService"'),
      );
      expect(
        manifest,
        contains('android:name=".service.NotificationActionReceiver"'),
      );
      expect(manifest, contains('android:exported="false"'));
    });

    test(
      'network_security_config restricts cleartext strictly to loopback',
      () {
        final config = File(
          'android/app/src/main/res/xml/network_security_config.xml',
        ).readAsStringSync();

        expect(config, contains('cleartextTrafficPermitted="false"'));
        expect(config, contains('127.0.0.1'));
        expect(config, contains('localhost'));
      },
    );

    test('source code contains no hardcoded real API key patterns', () {
      final patterns = [
        RegExp(r'sk-[A-Za-z0-9]{20,}'),
        RegExp(r'AIza[0-9A-Za-z_-]{30,}'),
        RegExp(r'ghp_[A-Za-z0-9]{30,}'),
      ];

      final roots = [Directory('lib'), Directory('android/app/src')];
      for (final root in roots) {
        if (!root.existsSync()) continue;
        for (final entity in root.listSync(recursive: true)) {
          if (entity is! File) continue;
          final ext = entity.path.split('.').last;
          if (!const ['dart', 'kt', 'xml', 'c', 'h'].contains(ext)) continue;
          final content = entity.readAsStringSync();
          for (final pattern in patterns) {
            expect(
              pattern.hasMatch(content),
              isFalse,
              reason: 'Potential hardcoded secret in ${entity.path}',
            );
          }
        }
      }
    });
  });

  group('Low-RAM & Bounded Buffer Stress Matrix', () {
    test('ErrorAlertCenter caps history at 100 under 500 rapid alerts', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final center = container.read(errorAlertCenterProvider.notifier);
      for (var i = 0; i < 500; i++) {
        center.report(
          category: ErrorCategory.unknown,
          severity: ErrorSeverity.warning,
          title: 'Alert $i',
          message: 'Stress message $i',
        );
      }

      expect(container.read(errorAlertCenterProvider).history.length, 100);
    });

    test('BrowserController caps captured APIs at 200 and survives crash', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final ctrl = container.read(browserControllerProvider.notifier);
      for (var i = 0; i < 500; i++) {
        ctrl.recordCapturedApi(
          method: 'GET',
          url: 'https://api.example.com/items/$i',
          status: 200,
        );
      }

      expect(
        container.read(browserControllerProvider).capturedApis.length,
        200,
      );
      ctrl.handleRendererCrash();
      expect(container.read(browserControllerProvider).rendererCrashed, isTrue);
      expect(container.read(browserControllerProvider).isLoading, isFalse);
    });

    test('TerminalTabSession bounds recentOutput under 50KB burst', () {
      final session = TerminalTabSession(
        id: 't1',
        title: 'Shell',
        terminal: Terminal(maxLines: 2000),
      );
      final burst = 'A' * 50000;
      session.recordOutput(burst);
      expect(session.recentOutput.length, 2048);
    });

    test('DeviceProfile applies strict low-RAM budgets', () {
      const low = DeviceProfile(
        isLowRam: true,
        totalRamMb: 3072,
        sdkInt: 29,
        manufacturer: 'generic',
      );
      expect(low.maxEditorTabs, 5);
      expect(low.maxSubagents, 1);
      expect(low.defaultBrowserLightMode, isTrue);
    });
  });

  group('Accessibility & Font-Scale Matrix (0.85x & 1.5x)', () {
    const reportService = HealthCheckService(
      storageWriteOk: true,
      freeSpaceBytes: 800 * 1024 * 1024,
      engineHealth: EngineHealth.healthy,
      enginePort: 4096,
      hasRouterKey: true,
      toolchainShell: '/system/bin/sh',
      hasToolchainExtras: true,
      ignoringBatteryOpt: true,
    );

    for (final scale in [0.85, 1.5]) {
      for (final size in [const Size(375, 812), const Size(1280, 800)]) {
        testWidgets(
          'Phase 8 screens render cleanly at ${size.width.toInt()}px & ${scale}x text',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);

            final report = reportService.evaluate();
            final overrides = [
              secureKeyStoreProvider.overrideWithValue(
                InMemorySecureKeyStore(),
              ),
              engineControllerProvider.overrideWith(_FakeEngine.new),
              storageControllerProvider.overrideWith(_FakeStorage.new),
              healthCheckControllerProvider.overrideWith(
                () => _FakeHealth(report),
              ),
            ];

            for (final screen in [
              const HealthCheckScreen(),
              const AppLockScreen(),
              const SetupWizardScreen(),
            ]) {
              await tester.pumpWidget(
                ProviderScope(
                  overrides: overrides,
                  child: MaterialApp(
                    theme: CadenceTheme.dark(),
                    home: MediaQuery(
                      data: MediaQueryData(
                        size: size,
                        textScaler: TextScaler.linear(scale),
                      ),
                      child: screen,
                    ),
                  ),
                ),
              );
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
            }
          },
        );
      }
    }
  });
}
