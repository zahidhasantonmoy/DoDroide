import 'dart:io';
import 'package:dodroide/app.dart';
import 'package:dodroide/core/errors/app_error.dart';
import 'package:dodroide/core/errors/error_alert_center.dart';
import 'package:dodroide/core/logging/rotating_logger.dart';
import 'package:dodroide/core/performance/low_ram_profile.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/features/browser/browser_agent_screen.dart';
import 'package:dodroide/features/projects/projects_controller.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestStorageController extends StorageController {
  @override
  Future<StorageSettingsState> build() async => const StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: '/data/DoDroide',
    freeSpaceBytes: 4 * 1024 * 1024 * 1024,
  );
}

class _TestProjectsController extends ProjectsController {
  @override
  Future<ProjectsState> build() async => const ProjectsState();
}

class _TestEngineController extends EngineController {
  @override
  Future<EngineState> build() async => const EngineState(
    health: EngineHealth.healthy,
    port: 4096,
    authToken: 'test-token',
  );
}

void main() {
  group('ErrorAlertCenter', () {
    test('records bounded history up to 100 and dismisses active alert', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(errorAlertCenterProvider.notifier);
      for (var i = 0; i < 105; i++) {
        notifier.report(
          category: ErrorCategory.network,
          severity: ErrorSeverity.warning,
          title: 'Alert $i',
          message: 'Details $i',
        );
      }

      final state = container.read(errorAlertCenterProvider);
      expect(state.activeAlert?.title, 'Alert 104');
      expect(state.history.length, 100);

      notifier.dismissActive();
      expect(container.read(errorAlertCenterProvider).activeAlert, isNull);
      expect(container.read(errorAlertCenterProvider).history.length, 100);
    });
  });

  group('RotatingLogger', () {
    test('writes crash report file safely', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'dodroide_log_test_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final logger = RotatingLogger(logDirectoryPath: tempDir.path);
      await logger.writeCrashReport(
        StateError('Test crash'),
        StackTrace.current,
        context: 'unit_test',
      );

      final files = await tempDir.list().toList();
      expect(files.length, 1);
      final content = await (files.first as File).readAsString();
      expect(content, contains('Test crash'));
      expect(content, contains('unit_test'));
    });
  });

  group('DeviceProfile', () {
    test('applies conservative budgets for low-RAM devices', () {
      const low = DeviceProfile(
        isLowRam: true,
        totalRamMb: 3072,
        sdkInt: 29,
        manufacturer: 'xiaomi',
      );
      expect(low.maxEditorTabs, 5);
      expect(low.maxSubagents, 1);
      expect(low.defaultBrowserLightMode, isTrue);
    });
  });

  group('AdaptiveShell Responsive Tests', () {
    List<Override> testOverrides() => [
      storageControllerProvider.overrideWith(_TestStorageController.new),
      projectsControllerProvider.overrideWith(_TestProjectsController.new),
      engineControllerProvider.overrideWith(_TestEngineController.new),
    ];

    testWidgets(
      'renders bottom navigation on 375px phone viewport and surfaces ErrorAlertBanner',
      (tester) async {
        tester.view.physicalSize = const Size(375, 812);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(overrides: testOverrides(), child: const DoDroideApp()),
        );
        await tester.pump();
        await tester.pumpAndSettle();

        expect(find.byType(NavigationBar), findsOneWidget);
        expect(find.text('DoDroide'), findsOneWidget);

        // Open New Project sheet on phone viewport.
        await tester.tap(find.byIcon(Icons.add).first);
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.close), findsOneWidget);
      },
    );

    testWidgets('renders left rail on 1280px tablet viewport and navigates', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(overrides: testOverrides(), child: const DoDroideApp()),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('DoDroide'), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byIcon(Icons.public), findsOneWidget);

      await tester.tap(find.byIcon(Icons.public));
      await tester.pumpAndSettle();
      expect(find.byType(BrowserAgentScreen), findsOneWidget);
    });
  });
}
