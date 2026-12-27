import 'dart:io';
import 'support/temp_dir.dart';
import 'package:dodroide/app.dart';
import 'package:dodroide/core/performance/low_ram_profile.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/engine/permission_evaluator.dart';
import 'package:dodroide/engine/tools/agent_tools.dart';
import 'package:dodroide/engine/tools/snapshot_manager.dart';
import 'package:dodroide/features/projects/projects_controller.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:dodroide/features/terminal/terminal_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _LowRamProfile extends LowRamProfileController {
  @override
  DeviceProfile build() => const DeviceProfile(
    isLowRam: true,
    totalRamMb: 3072,
    sdkInt: 29,
    manufacturer: 'xiaomi',
  );
}

class _FakeStorageCtrl extends StorageController {
  @override
  Future<StorageSettingsState> build() async => const StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: '/tmp/dodroide_p6',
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
  group('TerminalController Low-RAM & Bounded Buffer', () {
    test('caps open tabs at 3 on low-RAM devices', () async {
      final container = ProviderContainer(
        overrides: [deviceProfileProvider.overrideWith(_LowRamProfile.new)],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(terminalControllerProvider.notifier);
      expect(ctrl.maxTabs, 3);
      for (var i = 0; i < 6; i++) {
        await ctrl.openNewTab();
      }
      expect(container.read(terminalControllerProvider).tabs.length, 3);
    });

    test('bounds recentOutput ring buffer to 2048 chars', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ctrl = container.read(terminalControllerProvider.notifier);
      ctrl.openNewTab();
      final tab = container.read(terminalControllerProvider).tabs.first;
      tab.recordOutput('A' * 4000);
      expect(tab.recentOutput.length, 2048);
    });
  });

  group('AgentTools run_command & PermissionEvaluator', () {
    test(
      'blocks destructive rm -rf / and executes approved command via hook',
      () async {
        final perms = PermissionEvaluator.fromConfig(const {});
        expect(
          perms.evaluate('run_command', {'command': 'rm -rf /'}),
          ToolPermissionDecision.deny,
        );
        expect(
          perms.evaluate('run_command', {'command': 'echo ok'}),
          ToolPermissionDecision.ask,
        );

        final tempDir = await Directory.systemTemp.createTemp('dodroide_cmd_');
        addTearDown(() async => deleteTempDir(tempDir));
        final backend = LocalFsStorageBackend(rootPath: tempDir.path);
        String? executed;
        final tools = AgentTools(
          backend: backend,
          projectRelativeRoot: '',
          snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
          commandHook: (cmd) async {
            executed = cmd;
            return 'ok\n[exit 0]';
          },
        );

        final out = await tools.execute('run_command', {'command': 'echo ok'});
        expect(executed, 'echo ok');
        expect(out, contains('[exit 0]'));
      },
    );
  });

  group('TerminalScreen Responsive Tests', () {
    List<Override> overrides() => [
      storageControllerProvider.overrideWith(_FakeStorageCtrl.new),
      projectsControllerProvider.overrideWith(_FakeProjectsCtrl.new),
      engineControllerProvider.overrideWith(_FakeEngineCtrl.new),
    ];

    testWidgets('renders terminal & Extra Key Row on 375px phone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(overrides: overrides(), child: const DoDroideApp()),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.terminal).last);
      await tester.pumpAndSettle();

      expect(find.text('Tab'), findsOneWidget);
      expect(find.text('Ctrl'), findsOneWidget);
      expect(find.text('Alt'), findsOneWidget);
    });
  });
}
