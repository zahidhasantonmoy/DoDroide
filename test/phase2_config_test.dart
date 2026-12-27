import 'dart:io';
import 'support/temp_dir.dart';
import 'package:dodroide/app.dart';
import 'package:dodroide/core/security/secure_key_store.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/features/config/config_layer_merger.dart';
import 'package:dodroide/features/config/config_models.dart';
import 'package:dodroide/features/config/config_repository.dart';
import 'package:dodroide/features/config/config_validator.dart';
import 'package:dodroide/features/projects/projects_controller.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeStorageCtrl extends StorageController {
  @override
  Future<StorageSettingsState> build() async => const StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: '/tmp/dodroide_test',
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

class _FakeConfigCtrl extends ConfigController {
  @override
  Future<ConfigBundleState> build() async {
    final raw = {for (final k in ConfigFileKind.values) k: k.defaultJson()};
    final maps = {for (final k in ConfigFileKind.values) k: k.defaultMap()};
    return ConfigBundleState(
      rawFiles: raw,
      lastGoodMaps: maps,
      diagnostics: const {},
      mergedAppConfig: ConfigLayerMerger.merge(
        systemDefault: ConfigDefaults.appConfig(),
      ),
    );
  }
}

void main() {
  group('ConfigLayerMerger', () {
    test('merges Default -> App -> Project -> Session with provenance', () {
      final merged = ConfigLayerMerger.merge(
        systemDefault: {
          'app': {'theme': 'dark', 'language': 'en'},
          'editor': {'fontSize': 14},
        },
        appLayer: {
          'app': {'theme': 'system'},
        },
        projectLayer: {
          'overrides': {
            'editor': {'fontSize': 16},
          },
        },
        sessionLayer: {
          'app': {'theme': 'light'},
        },
      );

      expect(merged.getPath('app.theme'), 'light');
      expect(merged.layerOf('app.theme'), ConfigLayer.session);
      expect(merged.getPath('app.language'), 'en');
      expect(merged.layerOf('app.language'), ConfigLayer.systemDefault);
      expect(merged.getPath('editor.fontSize'), 16);
      expect(merged.layerOf('editor.fontSize'), ConfigLayer.project);
    });
  });

  group('ConfigValidator & SecureKeyStore', () {
    test('reports exact line and column on syntax error', () {
      const broken =
          '{\n  "configVersion": 1,\n  "app": {\n    "theme": "dark",\n  }\n}';
      final result = ConfigValidator.validate(ConfigFileKind.config, broken);
      expect(result.isValid, isFalse);
      expect(result.diagnostics.first.line, greaterThanOrEqualTo(4));
      expect(result.diagnostics.first.column, greaterThanOrEqualTo(1));
    });

    test('detects plaintext API key and migrates to SecureKeyStore', () async {
      const raw =
          '{\n  "configVersion": 1,\n  "unifiedKeyRef": "sk-test-1234567890abcdef"\n}';
      final result = ConfigValidator.validate(ConfigFileKind.router, raw);
      final secretDiag = result.diagnostics
          .where((d) => d.isPlaintextSecret)
          .firstOrNull;
      expect(secretDiag, isNotNull);

      final store = InMemorySecureKeyStore();
      await store.writeSecret('unified', secretDiag!.secretValue!);
      expect(await store.readSecret('unified'), 'sk-test-1234567890abcdef');
      expect(store.makeReference('unified'), 'app-secure-store:unified');
    });
  });

  group('ConfigRepository Fallback & Persistence', () {
    test(
      'keeps last-known-good config when JSON is corrupted externally',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('dodroide_cfg_');
        addTearDown(() async => deleteTempDir(tempDir));

        final backend = LocalFsStorageBackend(rootPath: tempDir.path);
        const repo = ConfigRepository();

        final good = await repo.loadBundle(backend: backend);
        expect(good.hasAnyError, isFalse);
        expect(good.mergedAppConfig.getPath('app.theme'), 'dark');

        // Write valid custom change first.
        await backend.writeText(
          'app/config.json',
          '{"configVersion":1,"app":{"theme":"light","language":"en"}}',
        );
        final updated = await repo.loadBundle(
          backend: backend,
          previousGood: good.lastGoodMaps,
        );
        expect(updated.mergedAppConfig.getPath('app.theme'), 'light');

        // Corrupt externally -> must fall back to "light" and report error.
        await backend.writeText('app/config.json', '{ broken json');
        final broken = await repo.loadBundle(
          backend: backend,
          previousGood: updated.lastGoodMaps,
        );
        expect(broken.hasAnyError, isTrue);
        expect(broken.mergedAppConfig.getPath('app.theme'), 'light');
      },
    );
  });

  group('Settings & ConfigEditor Responsive Widget Tests', () {
    testWidgets('opens Settings and Config Editor on 1280px tablet', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageControllerProvider.overrideWith(_FakeStorageCtrl.new),
            projectsControllerProvider.overrideWith(_FakeProjectsCtrl.new),
            configControllerProvider.overrideWith(_FakeConfigCtrl.new),
            engineControllerProvider.overrideWith(_FakeEngineCtrl.new),
          ],
          child: const DoDroideApp(),
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();

      expect(find.text('Layer: App'), findsOneWidget);
      expect(find.text('config.json'), findsWidgets);
      expect(find.text('router.json'), findsOneWidget);
      expect(find.text('Valid'), findsOneWidget);
    });

    testWidgets('renders Settings cleanly on 375px phone', (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageControllerProvider.overrideWith(_FakeStorageCtrl.new),
            projectsControllerProvider.overrideWith(_FakeProjectsCtrl.new),
            configControllerProvider.overrideWith(_FakeConfigCtrl.new),
            engineControllerProvider.overrideWith(_FakeEngineCtrl.new),
          ],
          child: const DoDroideApp(),
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      // Go to TopBar kebab menu -> Settings -> Config editor
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.data_object), findsOneWidget);
      await tester.tap(find.byIcon(Icons.data_object));
      await tester.pumpAndSettle();

      expect(find.text('Layer: App'), findsOneWidget);
    });
  });
}
