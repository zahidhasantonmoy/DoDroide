import 'package:dodroide/core/security/secure_key_store.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/features/setup/app_lock_controller.dart';
import 'package:dodroide/features/setup/app_lock_screen.dart';
import 'package:dodroide/features/setup/health_check_screen.dart';
import 'package:dodroide/features/setup/health_check_service.dart';
import 'package:dodroide/features/setup/setup_wizard_screen.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeEngineController extends EngineController {
  @override
  Future<EngineState> build() async => const EngineState(
    health: EngineHealth.healthy,
    port: 4096,
    authToken: 'test-token',
    ignoringBatteryOpt: true,
  );

  @override
  Future<void> restartEngine() async {}

  @override
  Future<void> requestBatteryOptimizationExemption() async {}
}

class _FakeStorageController extends StorageController {
  @override
  Future<StorageSettingsState> build() async => const StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: '/tmp/dodroide',
    freeSpaceBytes: 512 * 1024 * 1024,
  );
}

class _FakeHealthController extends HealthCheckController {
  _FakeHealthController(this._report);
  final HealthCheckReport _report;

  @override
  Future<HealthCheckReport> build() async => _report;

  @override
  Future<HealthCheckReport> runCheck() async {
    state = AsyncData(_report);
    return _report;
  }
}

void main() {
  group('AppLockController', () {
    test(
      'stores salted SHA-256 hash and locks out after 5 wrong PINs',
      () async {
        final store = InMemorySecureKeyStore();
        final container = ProviderContainer(
          overrides: [secureKeyStoreProvider.overrideWithValue(store)],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(appLockControllerProvider.notifier);
        await ctrl.setPin('1234');

        final savedHash = await store.readSecret('app_lock_pin_hash');
        final savedSalt = await store.readSecret('app_lock_pin_salt');
        expect(savedHash, isNotNull);
        expect(savedHash, isNot('1234'));
        expect(savedSalt, isNotNull);

        final t0 = DateTime(2026, 12, 23, 0, 0, 0);
        for (var i = 0; i < 4; i++) {
          expect(await ctrl.verifyPin('9999', nowOverride: t0), isFalse);
          expect(
            container.read(appLockControllerProvider).isLockedOutAt(t0),
            isFalse,
          );
        }

        expect(await ctrl.verifyPin('9999', nowOverride: t0), isFalse);
        final lockedState = container.read(appLockControllerProvider);
        expect(lockedState.failedAttempts, 5);
        expect(lockedState.isLockedOutAt(t0), isTrue);

        expect(await ctrl.verifyPin('1234', nowOverride: t0), isFalse);

        final tAfter = t0.add(const Duration(seconds: 31));
        expect(await ctrl.verifyPin('1234', nowOverride: tAfter), isTrue);
        final unlockedState = container.read(appLockControllerProvider);
        expect(unlockedState.isLocked, isFalse);
        expect(unlockedState.failedAttempts, 0);
      },
    );
  });

  group('HealthCheckService', () {
    test('accurately counts red, amber, and green probes', () {
      const service = HealthCheckService(
        storageWriteOk: false,
        freeSpaceBytes: 500 * 1024 * 1024,
        engineHealth: EngineHealth.healthy,
        enginePort: 4096,
        hasRouterKey: false,
        toolchainShell: '/system/bin/sh',
        hasToolchainExtras: false,
        ignoringBatteryOpt: false,
      );
      final report = service.evaluate();

      expect(report.items.length, 6);
      expect(report.redCount, 1);
      expect(report.amberCount, 3);
      expect(report.greenCount, 2);
      expect(report.isAllGreen, isFalse);
      expect(report.issueCount, 4);
    });
  });

  group('Phase 8 Responsive Widget Tests', () {
    testWidgets(
      'SetupWizardScreen transitions through 5 steps on 375x812 phone',
      (tester) async {
        tester.view.physicalSize = const Size(375, 812);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const service = HealthCheckService(
          storageWriteOk: true,
          freeSpaceBytes: 600 * 1024 * 1024,
          engineHealth: EngineHealth.healthy,
          enginePort: 4096,
          hasRouterKey: true,
          toolchainShell: '/system/bin/sh',
          hasToolchainExtras: true,
          ignoringBatteryOpt: true,
        );
        final report = service.evaluate();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureKeyStoreProvider.overrideWithValue(
                InMemorySecureKeyStore(),
              ),
              engineControllerProvider.overrideWith(_FakeEngineController.new),
              storageControllerProvider.overrideWith(
                _FakeStorageController.new,
              ),
              healthCheckControllerProvider.overrideWith(
                () => _FakeHealthController(report),
              ),
            ],
            child: MaterialApp(
              theme: CadenceTheme.dark(),
              home: const SetupWizardScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Step 1 of 5'), findsOneWidget);
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Step 2 of 5'), findsOneWidget);

        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Step 3 of 5'), findsOneWidget);

        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Step 4 of 5'), findsOneWidget);

        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Step 5 of 5'), findsOneWidget);
        expect(find.text('Finish'), findsOneWidget);
      },
    );

    testWidgets('HealthCheckScreen renders on 1280x800 tablet', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const service = HealthCheckService(
        storageWriteOk: true,
        freeSpaceBytes: 800 * 1024 * 1024,
        engineHealth: EngineHealth.healthy,
        enginePort: 4096,
        hasRouterKey: true,
        toolchainShell: '/system/bin/sh',
        hasToolchainExtras: true,
        ignoringBatteryOpt: true,
      );
      final report = service.evaluate();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            healthCheckControllerProvider.overrideWith(
              () => _FakeHealthController(report),
            ),
          ],
          child: MaterialApp(
            theme: CadenceTheme.dark(),
            home: const HealthCheckScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('All good'), findsOneWidget);
      expect(find.text('6/6 OK'), findsOneWidget);
      expect(find.text('Check now'), findsOneWidget);
    });

    testWidgets(
      'AppLockScreen accepts PIN entry and unlocks on 375x812 phone',
      (tester) async {
        tester.view.physicalSize = const Size(375, 812);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final store = InMemorySecureKeyStore();
        var unlocked = false;

        final container = ProviderContainer(
          overrides: [secureKeyStoreProvider.overrideWithValue(store)],
        );
        addTearDown(container.dispose);
        await container.read(appLockControllerProvider.notifier).setPin('2468');

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: CadenceTheme.dark(),
              home: AppLockScreen(onUnlocked: () => unlocked = true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (final digit in ['2', '4', '6', '8']) {
          await tester.tap(find.text(digit));
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(unlocked, isTrue);
      },
    );
  });
}
