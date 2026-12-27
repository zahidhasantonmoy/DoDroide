import 'dart:io';
import 'package:dodroide/app.dart';
import 'package:dodroide/core/i18n/app_localizations.dart';
import 'package:dodroide/core/router/app_router.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/engine_auth.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/engine/engine_server.dart';
import 'package:dodroide/features/browser/browser_controller.dart';
import 'package:dodroide/features/browser/browser_models.dart';
import 'package:dodroide/features/projects/projects_controller.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _FakeStorageController extends StorageController {
  @override
  Future<StorageSettingsState> build() async => const StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: '/tmp/dodroide',
    freeSpaceBytes: 1024 * 1024 * 1024,
  );
}

class _FakeProjectsController extends ProjectsController {
  @override
  Future<ProjectsState> build() async => const ProjectsState(projects: []);
}

class _FakeEngineController extends EngineController {
  @override
  Future<EngineState> build() async => const EngineState(
    health: EngineHealth.healthy,
    port: 4096,
    authToken: 'matrix-test-token',
    ignoringBatteryOpt: true,
  );
}

void main() {
  group('Locale & Back Navigation', () {
    test('AppLocalizations ships English and Bengali', () {
      // This used to assert English-only, which matched the delegate's
      // hardcoded 'en' but contradicted the Definition of Done. Bengali is
      // now loadable; bundled faces are Latin-only, so CadenceTypography
      // carries a Noto fallback for the script.
      expect(AppLocalizations.supportedLocales, const [
        Locale('en'),
        Locale('bn'),
      ]);
      expect(AppLocalizations.delegate.isSupported(const Locale('en')), isTrue);
      expect(AppLocalizations.delegate.isSupported(const Locale('bn')), isTrue);
      expect(
        AppLocalizations.delegate.isSupported(const Locale('fr')),
        isFalse,
      );
    });

    test('AdaptiveShell resolves logical parent routes for phone & tablet', () {
      expect(
        AdaptiveShell.resolveParentRoute('/settings/models', isTablet: false),
        '/settings',
      );
      expect(
        AdaptiveShell.resolveParentRoute('/settings/general', isTablet: false),
        '/settings',
      );
      expect(
        AdaptiveShell.resolveParentRoute('/settings', isTablet: false),
        '/more',
      );
      expect(
        AdaptiveShell.resolveParentRoute('/browser', isTablet: false),
        '/projects',
      );
      expect(
        AdaptiveShell.resolveParentRoute('/more', isTablet: false),
        '/projects',
      );
      expect(
        AdaptiveShell.resolveParentRoute('/diff', isTablet: false),
        '/workspace',
      );
      expect(
        AdaptiveShell.resolveParentRoute('/settings', isTablet: true),
        '/projects',
      );
      expect(
        AdaptiveShell.resolveParentRoute('/projects', isTablet: false),
        isNull,
      );
    });
  });

  group('Viewport x Theme Matrix (English-only)', () {
    for (final viewport in [
      (name: 'Phone', size: const Size(375, 812), expectBottomNav: true),
      (name: 'Tablet', size: const Size(1280, 800), expectBottomNav: false),
    ]) {
      for (final themeMode in [ThemeMode.dark, ThemeMode.light]) {
        testWidgets(
          '${viewport.name} (${viewport.size.width.toInt()}x${viewport.size.height.toInt()}) '
          '· ${themeMode.name} · en',
          (tester) async {
            tester.view.physicalSize = viewport.size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);

            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  storageControllerProvider.overrideWith(
                    _FakeStorageController.new,
                  ),
                  projectsControllerProvider.overrideWith(
                    _FakeProjectsController.new,
                  ),
                  engineControllerProvider.overrideWith(
                    _FakeEngineController.new,
                  ),
                  themeModeProvider.overrideWith((ref) => themeMode),
                ],
                child: const DoDroideApp(),
              ),
            );
            await tester.pump();
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
            if (viewport.expectBottomNav) {
              expect(find.byType(NavigationBar), findsOneWidget);
            } else {
              expect(find.byType(NavigationBar), findsNothing);
            }
          },
        );
      }
    }
  });

  group('End-to-End Security Gate', () {
    HttpOverrides? previousOverrides;

    setUp(() {
      previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
    });

    tearDown(() {
      HttpOverrides.global = previousOverrides;
    });

    test(
      'EngineServer rejects unauthenticated /health and accepts token header',
      () async {
        final auth = EngineAuth.generate();
        final server = EngineServer(auth: auth, preferredPort: 0);
        final port = await server.start();
        addTearDown(server.dispose);

        final uri = Uri.parse('http://127.0.0.1:$port/health');
        final unauth = await http.get(uri);
        expect(unauth.statusCode, 401);

        final ok = await http.get(
          uri,
          headers: {EngineAuth.tokenHeader: auth.token},
        );
        expect(ok.statusCode, 200);
      },
    );

    test(
      'BrowserController blocks unsafe schemes and masks password values',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final ctrl = container.read(browserControllerProvider.notifier);
        ctrl.openUrl('javascript:alert(1)');
        expect(container.read(browserControllerProvider).currentUrl, isEmpty);

        ctrl.openUrl('file:///etc/passwd');
        expect(container.read(browserControllerProvider).currentUrl, isEmpty);

        ctrl.recordAction(
          BrowserActionKind.type,
          'input[type=password]',
          value: 'super-secret-pass',
          isPassword: true,
        );
        final action = container.read(browserControllerProvider).actions.first;
        expect(action.displayValue, '••••••••');
        expect(action.toJson()['value'], '••••••••');
      },
    );
  });
}
