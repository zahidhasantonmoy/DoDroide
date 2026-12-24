import 'dart:convert';
import 'dart:io';
import 'package:dodroide/core/i18n/app_localizations.dart';
import 'package:dodroide/core/router/app_router.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/engine/repo_map.dart';
import 'package:dodroide/engine/rules_skills_loader.dart';
import 'package:dodroide/features/chat/slash_command_registry.dart';
import 'package:dodroide/features/github/github_models.dart';
import 'package:dodroide/features/github/github_service.dart';
import 'package:dodroide/features/plan/plan_controller.dart';
import 'package:dodroide/features/plan/plan_models.dart';
import 'package:dodroide/features/projects/projects_controller.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeEngine extends EngineController {
  @override
  Future<EngineState> build() async => const EngineState(
    health: EngineHealth.healthy,
    port: 4096,
    authToken: 't',
  );
}

class _FakeStorage extends StorageController {
  _FakeStorage(this.root);
  final String root;
  @override
  Future<StorageSettingsState> build() async => StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: root,
    freeSpaceBytes: 1024 * 1024 * 1024,
  );
}

class _FakeProjects extends ProjectsController {
  @override
  Future<ProjectsState> build() async => const ProjectsState();
}

void main() {
  group('P1-1 Bottom Nav Browser Tab', () {
    testWidgets('shows 6 destinations including Browser on 390px phone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineControllerProvider.overrideWith(_FakeEngine.new)],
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

      expect(find.text('Projects'), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('Code'), findsOneWidget);
      expect(find.text('Terminal'), findsOneWidget);
      expect(find.text('Browser'), findsOneWidget);
    });

    testWidgets('keeps 5 Stitch bottom nav items on 340px narrow phone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(340, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineControllerProvider.overrideWith(_FakeEngine.new)],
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

      expect(find.text('Projects'), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('Code'), findsOneWidget);
      expect(find.text('Terminal'), findsOneWidget);
      expect(find.text('Browser'), findsOneWidget);
    });
  });

  group('P1-2 GitHub REST Sync Service', () {
    test('verifies token, computes changes, commits and pushes', () async {
      final tempDir = await Directory.systemTemp.createTemp('dd_p12_git_');
      addTearDown(() async => tempDir.delete(recursive: true));
      final backend = LocalFsStorageBackend(rootPath: tempDir.path);
      await backend.writeText('README.md', '# Updated');

      final client = MockClient((req) async {
        final path = req.url.path;
        if (path == '/user') {
          return http.Response(jsonEncode({'login': 'octocat'}), 200);
        }
        if (path.endsWith('/git/ref/heads/main')) {
          return http.Response(
            jsonEncode({
              'object': {'sha': 'parent123'},
            }),
            200,
          );
        }
        if (path.endsWith('/git/commits/parent123')) {
          return http.Response(
            jsonEncode({
              'tree': {'sha': 'tree000'},
            }),
            200,
          );
        }
        if (path.endsWith('/git/blobs')) {
          return http.Response(jsonEncode({'sha': 'blob1'}), 201);
        }
        if (path.endsWith('/git/trees')) {
          return http.Response(jsonEncode({'sha': 'tree1'}), 201);
        }
        if (path.endsWith('/git/commits') && req.method == 'POST') {
          return http.Response(jsonEncode({'sha': 'commit999'}), 201);
        }
        return http.Response(jsonEncode({'ok': true}), 200);
      });

      final svc = GitHubService(client: client);
      expect(await svc.verifyToken('ghp_test'), 'octocat');

      const link = GitHubLinkConfig(
        owner: 'octocat',
        repo: 'demo',
        branch: 'main',
        lastSyncedCommitSha: 'parent123',
        fileHashes: {'README.md': 'oldhash'},
      );
      final status = await svc.computeStatus(
        token: 'ghp_test',
        backend: backend,
        projectRoot: '',
        link: link,
      );
      expect(status.status, GitSyncStatus.localChanges);
      expect(status.changes.length, 1);

      final pushed = await svc.commitAndPush(
        token: 'ghp_test',
        backend: backend,
        projectRoot: '',
        link: link,
        message: 'docs: update README',
      );
      expect(pushed.commitSha, 'commit999');
    });
  });

  group('P1-3 Plan -> Phases -> Build & Persistence', () {
    test(
      'parses plan block, pauses on failure, resumes after restart',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('dd_p13_plan_');
        addTearDown(() async => tempDir.delete(recursive: true));

        const raw = '''
Here is your plan:
```dodroide-plan
{
  "title": "Auth feature",
  "phases": [
    {"id": "p1", "title": "Models", "tasks": [{"id": "t1", "title": "Add User"}], "verification": "flutter analyze"},
    {"id": "p2", "title": "Service", "tasks": [{"id": "t2", "title": "Add AuthService"}], "verification": "flutter test"}
  ]
}
```
''';
        final parsed = PlanArtifact.parseFromAssistantText(raw);
        expect(parsed, isNotNull);
        expect(parsed!.phases.length, 2);

        final c1 = ProviderContainer(
          overrides: [
            storageControllerProvider.overrideWith(
              () => _FakeStorage(tempDir.path),
            ),
            projectsControllerProvider.overrideWith(_FakeProjects.new),
          ],
        );
        await c1.read(storageControllerProvider.future);
        await c1.read(planControllerProvider.notifier).setPlan(parsed);

        // Phase 1 passes, Phase 2 fails
        await c1
            .read(planControllerProvider.notifier)
            .runBuild(
              runner: (phase, {failureContext}) async {
                if (phase.id == 'p1') return (passed: true, report: 'OK');
                return (passed: false, report: 'Test failed');
              },
            );
        expect(c1.read(planControllerProvider)!.currentPhaseIndex, 1);
        expect(
          c1.read(planControllerProvider)!.phases[1].status,
          PlanPhaseStatus.failed,
        );
        c1.dispose();

        // Simulate restart — should resume at Phase 2 (index 1)
        final c2 = ProviderContainer(
          overrides: [
            storageControllerProvider.overrideWith(
              () => _FakeStorage(tempDir.path),
            ),
            projectsControllerProvider.overrideWith(_FakeProjects.new),
          ],
        );
        addTearDown(c2.dispose);
        await c2.read(storageControllerProvider.future);
        await c2.read(planControllerProvider.notifier).loadActivePlan();
        expect(c2.read(planControllerProvider)!.currentPhaseIndex, 1);
      },
    );
  });

  group('P1-4 Slash Palette & P1-5 RepoMapCache', () {
    test('typing /com filters to /commit and /compact', () {
      final filtered = SlashCommandRegistry.filter('/com');
      final names = filtered.map((e) => e.name).toList();
      expect(names, containsAll(['/commit', '/compact']));
      expect(names.first, anyOf('/commit', '/compact'));
    });

    test('loads custom skills from skills folder with frontmatter', () async {
      final tempDir = await Directory.systemTemp.createTemp('dd_p14_skill_');
      addTearDown(() async => tempDir.delete(recursive: true));
      final backend = LocalFsStorageBackend(rootPath: tempDir.path);
      await backend.writeText(
        'app/skills/review/SKILL.md',
        '---\nname: review\ndescription: Review code quality\n---\nPlease review carefully.',
      );
      final skills = await RulesSkillsLoader(backend).loadSkills();
      expect(skills.length, 1);
      expect(skills.first.name, '/review');
      expect(skills.first.description, 'Review code quality');
    });

    test(
      'RepoMapBuilder caches unchanged project scans across turns',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('dd_p15_cache_');
        addTearDown(() async => tempDir.delete(recursive: true));
        final backend = LocalFsStorageBackend(rootPath: tempDir.path);
        await backend.writeText('main.dart', 'class App {}');

        RepoMapBuilder.invalidate('cache_proj');
        final before = RepoMapBuilder.cacheBuildCount;
        final map1 = await RepoMapBuilder.build(
          backend,
          projectRelativeRoot: '',
          forceRefresh: true,
        );
        final map2 = await RepoMapBuilder.build(
          backend,
          projectRelativeRoot: '',
        );
        expect(map1, equals(map2));
        expect(RepoMapBuilder.cacheBuildCount, before + 1);
      },
    );
  });
}
