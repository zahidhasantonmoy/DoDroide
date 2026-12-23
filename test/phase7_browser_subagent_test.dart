import 'dart:convert';
import 'package:dodroide/app.dart';
import 'package:dodroide/core/errors/error_alert_center.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/features/browser/browser_controller.dart';
import 'package:dodroide/features/browser/browser_models.dart';
import 'package:dodroide/features/projects/projects_controller.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeStorageCtrl extends StorageController {
  @override
  Future<StorageSettingsState> build() async => const StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: '/tmp/dodroide_p7',
    freeSpaceBytes: 4 * 1024 * 1024 * 1024,
  );
}

class _FakeProjectsCtrl extends ProjectsController {
  @override
  Future<ProjectsState> build() async => const ProjectsState();
}

class _FakeEngineCtrl extends EngineController {
  @override
  Future<EngineState> build() async => const EngineState(
    health: EngineHealth.healthy,
    port: 4096,
    authToken: 'test-token',
  );
}

void main() {
  group('BrowserController Security, Ring Buffer & Masking', () {
    test('blocks javascript: and file:// URLs', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ctrl = container.read(browserControllerProvider.notifier);

      expect(ctrl.isUrlAllowed('javascript:alert(1)'), isFalse);
      expect(ctrl.isUrlAllowed('file:///etc/passwd'), isFalse);
      expect(ctrl.isUrlAllowed('https://example.com'), isTrue);
      expect(ctrl.isUrlAllowed('example.com'), isTrue);
    });

    test(
      'filters static assets, caps captured APIs at 200, and exports valid JSON',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final ctrl = container.read(browserControllerProvider.notifier);

        // Static assets must be ignored.
        ctrl.recordCapturedApi(
          method: 'GET',
          url: 'https://x.com/logo.png',
          status: 200,
        );
        ctrl.recordCapturedApi(
          method: 'GET',
          url: 'https://x.com/app.css',
          status: 200,
        );
        expect(container.read(browserControllerProvider).capturedApis, isEmpty);

        for (var i = 0; i < 250; i++) {
          ctrl.recordCapturedApi(
            method: 'GET',
            url: 'https://x.com/api/v1/item/$i',
            status: 200,
          );
        }

        final apis = container.read(browserControllerProvider).capturedApis;
        expect(apis.length, 200);

        final doc = jsonDecode(ctrl.buildApiDocJson()) as Map<String, dynamic>;
        expect(doc['schema'], 'dodroide-api-doc-v1');
        expect(doc['count'], 200);
      },
    );

    test('masks password values in display and JSON export', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ctrl = container.read(browserControllerProvider.notifier);

      ctrl.recordAction(
        BrowserActionKind.type,
        'input[type=password]',
        value: 'SuperSecret123!',
        isPassword: true,
      );
      final step = container.read(browserControllerProvider).actions.first;
      expect(step.displayValue, '••••••••');
      expect(step.toJson()['value'], '••••••••');
    });

    test(
      'pauses on submit approval and recovers from WebView renderer crash',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final ctrl = container.read(browserControllerProvider.notifier);

        final approvalFuture = ctrl.requestApproval(
          kind: BrowserActionKind.submit,
          url: 'https://example.com/signup',
          summary: 'Submit signup form?',
        );
        expect(
          container.read(browserControllerProvider).pendingApproval,
          isNotNull,
        );
        ctrl.resolveApproval(true);
        expect(await approvalFuture, isTrue);

        ctrl.handleRendererCrash();
        expect(
          container.read(browserControllerProvider).rendererCrashed,
          isTrue,
        );
        expect(
          container.read(errorAlertCenterProvider).activeAlert?.code,
          'WEBVIEW_CRASH',
        );
      },
    );
  });

  group('BrowserAgentScreen Responsive Tests', () {
    List<Override> overrides() => [
      storageControllerProvider.overrideWith(_FakeStorageCtrl.new),
      projectsControllerProvider.overrideWith(_FakeProjectsCtrl.new),
      engineControllerProvider.overrideWith(_FakeEngineCtrl.new),
    ];

    testWidgets('renders BrowserAgentScreen cleanly on 1280px tablet', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(overrides: overrides(), child: const DoDroideApp()),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.public));
      await tester.pumpAndSettle();

      expect(find.text('Browser agent ready (Lazy WebView)'), findsOneWidget);
      expect(find.text('Light mode'), findsOneWidget);
      expect(find.text('Take over'), findsOneWidget);
    });

    test(
      'shouldInjectApiCapture respects opt-in and skips Turnstile/OAuth domains',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final ctrl = container.read(browserControllerProvider.notifier);

        // Off by default for natural browsing
        expect(
          ctrl.shouldInjectApiCapture('https://api.example.com/v1'),
          isFalse,
        );

        ctrl.toggleApiCapture();
        expect(
          ctrl.shouldInjectApiCapture('https://api.example.com/v1'),
          isTrue,
        );
        expect(
          ctrl.shouldInjectApiCapture(
            'https://challenges.cloudflare.com/cdn-cgi',
          ),
          isFalse,
        );
        expect(
          ctrl.shouldInjectApiCapture('https://accounts.google.com/o/oauth2'),
          isFalse,
        );
      },
    );

    testWidgets(
      'syncs URL opened from Chat and expands compact tools on 375x812 phone',
      (tester) async {
        tester.view.physicalSize = const Size(375, 812);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final container = ProviderContainer(overrides: overrides());
        addTearDown(container.dispose);

        // Simulate Chat browser_open before visiting /browser
        container
            .read(browserControllerProvider.notifier)
            .openUrl('https://www.google.com');

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const DoDroideApp(),
          ),
        );
        await tester.pump();
        await tester.pumpAndSettle();

        // Navigate via More -> Browser (or bottom nav Browser tab)
        await tester.tap(find.text('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Browser').first);
        await tester.pumpAndSettle();

        expect(find.text('https://www.google.com'), findsOneWidget);
        expect(find.text('Desktop site'), findsNothing);

        // Expand Tools drawer
        await tester.tap(find.byTooltip('Browser tools'));
        await tester.pumpAndSettle();
        expect(find.text('Desktop site'), findsOneWidget);
        expect(find.text('API capture'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
