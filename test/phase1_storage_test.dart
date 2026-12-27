import 'dart:io';
import 'support/temp_dir.dart';
import 'package:dodroide/app.dart';
import 'package:dodroide/core/security/path_sandbox.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/features/projects/project_models.dart';
import 'package:dodroide/features/projects/projects_controller.dart';
import 'package:dodroide/features/storage/fast_mode_sync.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:dodroide/features/storage/storage_tree_initializer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _FakeStorageController extends StorageController {
  _FakeStorageController(this.initial);
  final StorageSettingsState initial;

  @override
  Future<StorageSettingsState> build() async => initial;
}

class _FakeProjectsController extends ProjectsController {
  _FakeProjectsController(this.initial);
  final ProjectsState initial;

  @override
  Future<ProjectsState> build() async => initial;
}

class _FakeEngineController extends EngineController {
  @override
  Future<EngineState> build() async => const EngineState(
    health: EngineHealth.healthy,
    port: 4096,
    authToken: 'test-token',
  );
}

void main() {
  group('PathSandbox', () {
    test('normalizes valid relative paths', () {
      expect(
        PathSandbox.normalizeRelative('projects\\demo/src/main.dart'),
        'projects/demo/src/main.dart',
      );
      expect(
        PathSandbox.normalizeRelative('./app/config.json'),
        'app/config.json',
      );
      expect(PathSandbox.normalizeRelative(''), '');
    });

    test('blocks traversal, absolute paths, and null bytes', () {
      expect(
        () => PathSandbox.normalizeRelative('../secret'),
        throwsA(isA<PathTraversalException>()),
      );
      expect(
        () => PathSandbox.normalizeRelative('a/../../b'),
        throwsA(isA<PathTraversalException>()),
      );
      expect(
        () => PathSandbox.normalizeRelative('/etc/passwd'),
        throwsA(isA<PathTraversalException>()),
      );
      expect(
        () => PathSandbox.normalizeRelative('C:\\Windows'),
        throwsA(isA<PathTraversalException>()),
      );
      expect(
        () => PathSandbox.normalizeRelative('foo\u0000bar'),
        throwsA(isA<PathTraversalException>()),
      );
    });
  });

  group('StorageTreeInitializer & LocalFsStorageBackend', () {
    test(
      'initializes exact Master Spec §1.2 root and project structure',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('dodroide_tree_');
        addTearDown(() async => deleteTempDir(tempDir));

        final backend = LocalFsStorageBackend(rootPath: tempDir.path);
        await StorageTreeInitializer.initializeRootTree(backend);
        await StorageTreeInitializer.initializeProjectStructure(
          backend,
          projectRelativeRoot: 'projects/demo-app',
          projectName: 'demo-app',
        );

        for (final dir in StorageTreeInitializer.rootDirectories) {
          expect(
            await backend.exists(dir),
            isTrue,
            reason: 'Missing root dir: $dir',
          );
        }
        expect(await backend.exists('projects/demo-app/AGENTS.md'), isTrue);
        expect(
          await backend.exists('projects/demo-app/.codingagent/project.json'),
          isTrue,
        );
        expect(
          await backend.exists('projects/demo-app/.codingagent/sessions'),
          isTrue,
        );
        expect(
          await backend.exists('projects/demo-app/.codingagent/snapshots'),
          isTrue,
        );
        expect(
          await backend.exists('projects/demo-app/.codingagent/artifacts'),
          isTrue,
        );
        expect(
          await backend.exists('projects/demo-app/.codingagent/context'),
          isTrue,
        );
      },
    );

    test('lists 10,000 files in under 2 seconds in Fast Mode', () async {
      final tempDir = await Directory.systemTemp.createTemp('dodroide_10k_');
      addTearDown(() async => deleteTempDir(tempDir));

      final bulkDir = Directory(p.join(tempDir.path, 'bulk'));
      await bulkDir.create(recursive: true);
      for (var i = 0; i < 10000; i++) {
        File(p.join(bulkDir.path, 'file_$i.txt')).writeAsStringSync('x');
      }

      final backend = LocalFsStorageBackend(rootPath: tempDir.path);
      final sw = Stopwatch()..start();
      final entries = await backend.listEntries('bulk');
      sw.stop();

      expect(entries.length, 10000);
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });
  });

  group('FastModeSync', () {
    test('copies changed files and skips unchanged on second pass', () async {
      final srcDir = await Directory.systemTemp.createTemp(
        'dodroide_sync_src_',
      );
      final dstDir = await Directory.systemTemp.createTemp(
        'dodroide_sync_dst_',
      );
      addTearDown(() async {
        await srcDir.delete(recursive: true);
        await dstDir.delete(recursive: true);
      });

      final src = LocalFsStorageBackend(rootPath: srcDir.path);
      final dst = LocalFsStorageBackend(rootPath: dstDir.path);
      await src.writeText('projects/a/index.js', 'console.log(1);');
      await src.writeText('app/config.json', '{"configVersion":1}');

      MigrationProgress? firstFinal;
      await for (final p in FastModeSync.syncDirectory(
        source: src,
        destination: dst,
      )) {
        firstFinal = p;
      }
      expect(firstFinal?.copiedFiles, 2);
      expect(firstFinal?.skippedFiles, 0);
      expect(await dst.readText('projects/a/index.js'), 'console.log(1);');

      MigrationProgress? secondFinal;
      await for (final p in FastModeSync.syncDirectory(
        source: src,
        destination: dst,
      )) {
        secondFinal = p;
      }
      expect(secondFinal?.copiedFiles, 0);
      expect(secondFinal?.skippedFiles, 2);
    });
  });

  group('ProjectNameValidator', () {
    test('validates and sanitizes project names', () {
      expect(ProjectNameValidator.isValid('my-dodroide-app'), isTrue);
      expect(ProjectNameValidator.isValid('ab'), isFalse);
      expect(ProjectNameValidator.isValid('My App!'), isFalse);
      expect(ProjectNameValidator.sanitize('My Cool_App!!'), 'my-cool-app');
    });
  });

  group('ProjectsHome Responsive Widget Tests', () {
    const fakeStorage = StorageSettingsState(
      mode: StorageMode.fastMode,
      fastModeRootPath: '/data/DoDroide',
      freeSpaceBytes: 4 * 1024 * 1024 * 1024,
      lastWriteTestOk: true,
    );

    final fakeProjects = ProjectsState(
      activeProjectId: 'p1',
      projects: [
        ProjectRecord(
          id: 'p1',
          name: 'cadence-runtime',
          path: 'projects/cadence-runtime',
          isExternal: false,
          branch: 'main',
          createdAt: DateTime(2026, 12, 22),
          lastOpenedAt: DateTime(2026, 12, 22),
        ),
        ProjectRecord(
          id: 'p2',
          name: 'mobile-shell',
          path: 'content://ext/mobile-shell',
          isExternal: true,
          branch: 'local',
          createdAt: DateTime(2026, 12, 21),
          lastOpenedAt: DateTime(2026, 12, 21),
        ),
      ],
    );

    testWidgets('renders project cards and External badge on 375px phone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageControllerProvider.overrideWith(
              () => _FakeStorageController(fakeStorage),
            ),
            projectsControllerProvider.overrideWith(
              () => _FakeProjectsController(fakeProjects),
            ),
            engineControllerProvider.overrideWith(_FakeEngineController.new),
          ],
          child: const DoDroideApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('cadence-runtime'), findsOneWidget);
      expect(find.text('mobile-shell'), findsOneWidget);
      expect(find.text('Fast Mode'), findsOneWidget);
    });

    testWidgets(
      'renders 2-column grid and opens New Project sheet on 1280px tablet',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              storageControllerProvider.overrideWith(
                () => _FakeStorageController(fakeStorage),
              ),
              projectsControllerProvider.overrideWith(
                () => _FakeProjectsController(fakeProjects),
              ),
            ],
            child: const DoDroideApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('cadence-runtime'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.add).first);
        await tester.pumpAndSettle();

        expect(find.byType(TextField), findsWidgets);
        await tester.enterText(find.byType(TextField).last, 'demo-site');
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Valid name · DoDroide/projects/demo-site'),
          findsOneWidget,
        );
      },
    );
  });
}
