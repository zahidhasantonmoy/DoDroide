import 'dart:convert';
import 'dart:io';
import 'support/temp_dir.dart';
import 'package:dodroide/app.dart';
import 'package:dodroide/engine/agent_loop.dart';
import 'package:dodroide/engine/context_compactor.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/engine/llm_router.dart';
import 'package:dodroide/engine/permission_evaluator.dart';
import 'package:dodroide/engine/rules_skills_loader.dart';
import 'package:dodroide/engine/session_journal.dart';
import 'package:dodroide/engine/subagent_manager.dart';
import 'package:dodroide/engine/tools/agent_tools.dart';
import 'package:dodroide/engine/tools/snapshot_manager.dart';
import 'package:dodroide/features/config/config_layer_merger.dart';
import 'package:dodroide/features/config/config_models.dart';
import 'package:dodroide/features/config/config_repository.dart';
import 'package:dodroide/features/projects/projects_controller.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeStorageCtrl extends StorageController {
  @override
  Future<StorageSettingsState> build() async => const StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: '/tmp/dodroide_p4',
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
  Future<ConfigBundleState> build() async => ConfigBundleState(
    rawFiles: {for (final k in ConfigFileKind.values) k: k.defaultJson()},
    lastGoodMaps: {for (final k in ConfigFileKind.values) k: k.defaultMap()},
    diagnostics: const {},
    mergedAppConfig: ConfigLayerMerger.merge(
      systemDefault: ConfigDefaults.appConfig(),
    ),
  );
}

void main() {
  group('LlmRouter Fallback & 429 Cooldown', () {
    test(
      'fails over to backup provider on HTTP 429 and tracks cooldown',
      () async {
        var calls = 0;
        final client = MockClient((req) async {
          calls++;
          if (req.url.host == 'provider-a.example.com') {
            return http.Response(
              'rate limited',
              429,
              headers: {'retry-after': '30'},
            );
          }
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'Hello from backup!'},
                },
              ],
            }),
            200,
          );
        });

        final router = LlmRouter(client: client, maxRetries: 0);
        final resp = await router.chatCompletion(
          providers: const [
            ProviderEndpoint(
              name: 'provider-a',
              baseUrl: 'https://provider-a.example.com/v1',
              model: 'm1',
            ),
            ProviderEndpoint(
              name: 'provider-b',
              baseUrl: 'https://provider-b.example.com/v1',
              model: 'm2',
            ),
          ],
          messages: const [
            {'role': 'user', 'content': 'Hi'},
          ],
        );

        expect(calls, 2);
        expect(resp.providerName, 'provider-b');
        expect(resp.content, 'Hello from backup!');
        expect(router.isInCooldown('provider-a'), isTrue);
      },
    );
  });

  group('AgentLoop End-to-End Tool + Approval + Undo', () {
    test(
      'creates hello.txt after approval and reverts cleanly with undo',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'dodroide_agent_',
        );
        addTearDown(() async => deleteTempDir(tempDir));

        final backend = LocalFsStorageBackend(rootPath: tempDir.path);
        final snapshots = SnapshotManager(
          backend,
          projectRelativeRoot: 'projects/test',
        );
        final tools = AgentTools(
          backend: backend,
          projectRelativeRoot: 'projects/test',
          snapshots: snapshots,
        );

        var turn = 0;
        final client = MockClient((req) async {
          turn++;
          if (turn == 1) {
            return http.Response(
              jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content': 'Creating hello.txt now.',
                      'tool_calls': [
                        {
                          'id': 'call_1',
                          'type': 'function',
                          'function': {
                            'name': 'write_file',
                            'arguments': jsonEncode({
                              'path': 'hello.txt',
                              'content': 'Hello DoDroide',
                            }),
                          },
                        },
                      ],
                    },
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'Done creating hello.txt.'},
                },
              ],
            }),
            200,
          );
        });

        final loop = AgentLoop(
          router: LlmRouter(client: client),
          tools: tools,
          permissions: PermissionEvaluator.fromConfig(
            ConfigDefaults.permissionsConfig(),
          ),
          rulesLoader: RulesSkillsLoader(backend),
          journal: SessionJournal(backend),
          projectRelativeRoot: 'projects/test',
          projectName: 'test',
        );

        var approvalAsked = false;
        final events = <AgentLoopEvent>[];
        await loop.run(
          sessionId: 'sess_e2e',
          mode: AgentMode.fast,
          providers: const [
            ProviderEndpoint(
              name: 'mock',
              baseUrl: 'https://mock.example.com/v1',
              model: 'mock-1',
            ),
          ],
          conversation: const [
            {'role': 'user', 'content': 'Create hello.txt'},
          ],
          requestApproval: (toolName, args, summary) async {
            approvalAsked = true;
            expect(toolName, 'write_file');
            return true;
          },
          onEvent: events.add,
        );

        expect(approvalAsked, isTrue);
        expect(await backend.exists('projects/test/hello.txt'), isTrue);
        expect(
          await backend.readText('projects/test/hello.txt'),
          'Hello DoDroide',
        );

        // Undo must restore exact prior state (file removed).
        final reverted = await snapshots.undoLast();
        expect(reverted, 'hello.txt');
        expect(await backend.exists('projects/test/hello.txt'), isFalse);
      },
    );
  });

  group('ContextCompactor & SubagentManager', () {
    test('compacts older messages while preserving recent turns', () {
      const compactor = ContextCompactor(
        tokenBudget: 1000,
        keepRecentMessages: 2,
      );
      final msgs = [
        {'role': 'system', 'content': 'You are DoDroide.'},
        for (var i = 0; i < 12; i++)
          {
            'role': i.isEven ? 'user' : 'assistant',
            'content':
                'Message $i with detailed code context and explanation ' * 15,
          },
      ];
      final result = compactor.compact(msgs);
      expect(result.didCompact, isTrue);
      expect(result.tokensAfter, lessThan(result.tokensBefore));
      expect(result.messages.last['content'], msgs.last['content']);
    });

    test('enforces low-RAM concurrency cap of 1', () async {
      final mgr = SubagentManager(maxConcurrent: 1);
      var concurrent = 0;
      var peak = 0;

      await Future.wait([
        for (var i = 0; i < 4; i++)
          mgr.run(() async {
            concurrent++;
            if (concurrent > peak) peak = concurrent;
            await Future<void>.delayed(const Duration(milliseconds: 10));
            concurrent--;
          }),
      ]);
      expect(peak, 1);
    });
  });

  group('ChatScreen, Models & Permissions Responsive Tests', () {
    List<Override> overrides() => [
      storageControllerProvider.overrideWith(_FakeStorageCtrl.new),
      projectsControllerProvider.overrideWith(_FakeProjectsCtrl.new),
      engineControllerProvider.overrideWith(_FakeEngineCtrl.new),
      configControllerProvider.overrideWith(_FakeConfigCtrl.new),
    ];

    testWidgets('renders ChatScreen on 375px phone', (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(overrides: overrides(), child: const DoDroideApp()),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.forum_outlined));
      await tester.pumpAndSettle();

      expect(find.text('What are we building?'), findsOneWidget);
      expect(find.text('Build'), findsOneWidget);
      await tester.tap(find.text('Build'));
      await tester.pumpAndSettle();
      expect(find.text('Select agent mode'), findsOneWidget);
      expect(find.textContaining('Outline steps'), findsOneWidget);
      expect(find.textContaining('Answer questions'), findsOneWidget);
    });

    testWidgets(
      'renders ModelsKeysScreen FLAG_SECURE and Permissions on 1280px tablet',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(overrides: overrides(), child: const DoDroideApp()),
        );
        await tester.pump();
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Models & keys'));
        await tester.pumpAndSettle();
        expect(find.text('FLAG_SECURE'), findsOneWidget);

        await tester.tap(find.text('Agent & permissions'));
        await tester.pumpAndSettle();
        expect(find.text('askRisky'), findsOneWidget);
      },
    );
  });
}
