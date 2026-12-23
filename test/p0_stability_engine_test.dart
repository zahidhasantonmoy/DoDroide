import 'package:dodroide/core/errors/app_error.dart';
import 'package:dodroide/core/errors/error_alert_center.dart';
import 'package:dodroide/core/i18n/app_localizations.dart';
import 'package:dodroide/core/router/app_router.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/platform/background_channel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeEngineController extends EngineController {
  _FakeEngineController(this._initial);
  final EngineState _initial;

  @override
  Future<EngineState> build() async => _initial;
}

class _NoopBackgroundChannel extends BackgroundChannel {
  const _NoopBackgroundChannel();

  @override
  Future<void> startService({
    required int port,
    required String token,
    String title = 'DoDroide Running',
    String body = 'Engine ready',
    int activeCount = 0,
  }) async {}

  @override
  Future<void> armWatchdog() async {}

  @override
  Future<bool> isIgnoringBatteryOptimizations() async => true;
}

void main() {
  group('P0-1 Non-fatal vs Fatal error routing', () {
    test('non-fatal error sets activeToast and not activeFatalAlert', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.unknown,
            severity: ErrorSeverity.error,
            title: 'Disposed ref',
            message: 'Simulated non-fatal error',
            isFatal: false,
          );

      final s = container.read(errorAlertCenterProvider);
      expect(s.activeFatalAlert, isNull);
      expect(s.activeToast?.title, 'Disposed ref');
      expect(s.history.length, 1);

      container.read(errorAlertCenterProvider.notifier).dismissToast();
      expect(container.read(errorAlertCenterProvider).activeToast, isNull);
      expect(container.read(errorAlertCenterProvider).history.length, 1);
    });

    test('fatal error sets activeFatalAlert for shell banner', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.engine,
            severity: ErrorSeverity.critical,
            title: 'Fatal crash',
            message: 'Fatal failure',
            isFatal: true,
          );

      final s = container.read(errorAlertCenterProvider);
      expect(s.activeFatalAlert?.title, 'Fatal crash');
      expect(s.activeToast, isNull);
    });
  });

  group('P0-2 EngineController health & recovery', () {
    test(
      'transitions healthy -> offline when killed -> healthy on recovery',
      () async {
        final container = ProviderContainer(
          overrides: [
            backgroundChannelProvider.overrideWithValue(
              const _NoopBackgroundChannel(),
            ),
            engineWatchdogIntervalProvider.overrideWithValue(
              const Duration(milliseconds: 200),
            ),
          ],
        );
        addTearDown(container.dispose);

        final booted = await container.read(engineControllerProvider.future);
        expect(booted.health, EngineHealth.healthy);

        // Simulate engine process killed.
        await container
            .read(engineControllerProvider.notifier)
            .stopServerForRecoveryTest();

        // Wait for first recovery check to mark offline/starting and second to restart.
        await container
            .read(engineControllerProvider.notifier)
            .checkHealthNow();
        var afterFirstFail = container
            .read(engineControllerProvider)
            .valueOrNull;
        expect(
          afterFirstFail?.health == EngineHealth.offline ||
              afterFirstFail?.health == EngineHealth.starting,
          isTrue,
        );

        await container
            .read(engineControllerProvider.notifier)
            .checkHealthNow();
        final recovered = container.read(engineControllerProvider).valueOrNull;
        expect(recovered?.health, EngineHealth.healthy);
      },
    );

    testWidgets(
      'TopBar chip shows Engine (green) even when error history is non-empty',
      (tester) async {
        tester.view.physicalSize = const Size(375, 812);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final container = ProviderContainer(
          overrides: [
            engineControllerProvider.overrideWith(
              () => _FakeEngineController(
                const EngineState(
                  health: EngineHealth.healthy,
                  port: 4096,
                  authToken: 'tok',
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container.read(engineControllerProvider.future);
        container
            .read(errorAlertCenterProvider.notifier)
            .report(
              category: ErrorCategory.unknown,
              severity: ErrorSeverity.warning,
              title: 'Past warning',
              message: 'Should not turn engine chip red',
            );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: CadenceTheme.dark(),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: const AdaptiveShell(
                location: '/projects',
                child: SizedBox.shrink(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Engine'), findsOneWidget);
        expect(find.text('Engine off'), findsNothing);
        expect(find.text('4096'), findsNothing);
      },
    );
  });
}
