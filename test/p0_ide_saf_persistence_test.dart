import 'dart:io';
import 'support/temp_dir.dart';
import 'package:dodroide/core/errors/error_alert_center.dart';
import 'package:dodroide/features/ide/ide_controller.dart';
import 'package:dodroide/features/projects/project_models.dart';
import 'package:dodroide/features/projects/projects_controller.dart';
import 'package:dodroide/features/storage/project_storage_resolver.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:dodroide/platform/saf_channel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestStorageCtrl extends StorageController {
  _TestStorageCtrl(this.rootPath);
  final String rootPath;

  @override
  Future<StorageSettingsState> build() async => StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: rootPath,
    freeSpaceBytes: 4 * 1024 * 1024 * 1024,
  );
}

class _TestProjectsCtrl extends ProjectsController {
  _TestProjectsCtrl(this.proj);
  final ProjectRecord proj;

  @override
  Future<ProjectsState> build() async =>
      ProjectsState(projects: [proj], activeProjectId: proj.id);
}

void main() {
  group('P0-6 File Creation, SAF Resolver & Persistence', () {
    test(
      'ProjectStorageResolver routes external SAF projects to SafStorageBackend',
      () {
        final repo = StorageRepository(safChannel: const SafChannel());
        const storage = StorageSettingsState(
          mode: StorageMode.fastMode,
          fastModeRootPath: '/tmp/fast',
          freeSpaceBytes: 1024,
        );
        final extProj = ProjectRecord(
          id: 'ext_1',
          name: 'my-ext',
          path:
              'content://com.android.externalstorage.documents/tree/primary%3ADev',
          safUri:
              'content://com.android.externalstorage.documents/tree/primary%3ADev',
          isExternal: true,
          branch: 'local',
          createdAt: DateTime.now(),
          lastOpenedAt: DateTime.now(),
        );

        final resolved = ProjectStorageResolver.resolve(
          repository: repo,
          storage: storage,
          activeProject: extProj,
        );
        expect(resolved.backend, isA<SafStorageBackend>());
        expect(resolved.relativeRoot, '');
      },
    );

    test(
      'creates 5 files immediately in tree and persists edits across restart',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('dd_p06_ide_');
        addTearDown(() async => deleteTempDir(tempDir));

        final projDir = Directory('${tempDir.path}/projects/demo');
        await projDir.create(recursive: true);

        final proj = ProjectRecord(
          id: 'managed_demo',
          name: 'demo',
          path: 'projects/demo',
          isExternal: false,
          branch: 'main',
          createdAt: DateTime.now(),
          lastOpenedAt: DateTime.now(),
        );

        final c1 = ProviderContainer(
          overrides: [
            storageControllerProvider.overrideWith(
              () => _TestStorageCtrl(tempDir.path),
            ),
            projectsControllerProvider.overrideWith(
              () => _TestProjectsCtrl(proj),
            ),
          ],
        );
        await c1.read(ideControllerProvider.future);
        final ide = c1.read(ideControllerProvider.notifier);

        final files = ['f1.txt', 'f2.txt', 'src/a.dart', 'src/b.dart', 'f5.md'];
        for (final f in files) {
          await ide.createFile(f);
        }

        final state1 = c1.read(ideControllerProvider).valueOrNull!;
        final rootNames = (state1.dirCache[''] ?? const [])
            .map((e) => e.name)
            .toSet();
        final srcNames = (state1.dirCache['src'] ?? const [])
            .map((e) => e.name)
            .toSet();
        expect(rootNames, containsAll(['f1.txt', 'f2.txt', 'src', 'f5.md']));
        expect(srcNames, containsAll(['a.dart', 'b.dart']));

        // Edit f1.txt and flush (simulates app pause/kill).
        ide.updateTabContent('f1.txt', 'persisted line');
        await ide.flushAllDirtyTabs();
        expect(c1.read(errorAlertCenterProvider).activeToast, isNull);
        c1.dispose();

        // Simulate app restart with a brand new ProviderContainer.
        final c2 = ProviderContainer(
          overrides: [
            storageControllerProvider.overrideWith(
              () => _TestStorageCtrl(tempDir.path),
            ),
            projectsControllerProvider.overrideWith(
              () => _TestProjectsCtrl(proj),
            ),
          ],
        );
        addTearDown(c2.dispose);
        await c2.read(ideControllerProvider.future);
        await c2.read(ideControllerProvider.notifier).openFile('f1.txt');
        final reopened = c2.read(ideControllerProvider).valueOrNull!.activeTab;
        expect(reopened?.content, 'persisted line');

        for (final f in files) {
          expect(await File('${projDir.path}/$f').exists(), isTrue);
        }
      },
    );
  });
}
