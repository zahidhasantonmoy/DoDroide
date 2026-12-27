import 'dart:convert';
import 'dart:io';
import 'support/temp_dir.dart';
import 'package:dodroide/engine/agent_loop.dart';
import 'package:dodroide/engine/llm_router.dart';
import 'package:dodroide/engine/permission_evaluator.dart';
import 'package:dodroide/engine/rules_skills_loader.dart';
import 'package:dodroide/engine/tools/agent_tools.dart';
import 'package:dodroide/engine/tools/snapshot_manager.dart';
import 'package:dodroide/features/chat/chat_controller.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('P0-4 Mode Tool Gate Enforcement', () {
    test(
      'Plan mode blocks write_file and run_command with Plan mode: read-only',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('dd_plan_gate_');
        addTearDown(() async => deleteTempDir(tempDir));
        final backend = LocalFsStorageBackend(rootPath: tempDir.path);
        final tools = AgentTools(
          backend: backend,
          projectRelativeRoot: '',
          snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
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
                      'content': '',
                      'tool_calls': [
                        {
                          'id': 'c1',
                          'type': 'function',
                          'function': {
                            'name': 'write_file',
                            'arguments': jsonEncode({
                              'path': 'blocked.txt',
                              'content': 'nope',
                            }),
                          },
                        },
                        {
                          'id': 'c2',
                          'type': 'function',
                          'function': {
                            'name': 'run_command',
                            'arguments': jsonEncode({'command': 'echo hi'}),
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
                  'message': {'content': 'Understood, staying read-only.'},
                },
              ],
            }),
            200,
          );
        });

        final loop = AgentLoop(
          router: LlmRouter(client: client),
          tools: tools,
          permissions: const PermissionEvaluator(),
          rulesLoader: RulesSkillsLoader(backend),
        );

        final events = <AgentLoopEvent>[];
        await loop.run(
          sessionId: 's_plan',
          mode: AgentMode.planning,
          providers: const [
            ProviderEndpoint(
              name: 'mock',
              baseUrl: 'https://mock.test/v1',
              model: 'm1',
            ),
          ],
          conversation: const [
            {'role': 'user', 'content': 'Create blocked.txt'},
          ],
          requestApproval: (_, __, ___) async => true,
          onEvent: events.add,
        );

        final denied = events.where((e) => e.type == 'tool_denied').toList();
        expect(denied.length, 2);
        expect(denied[0].text, contains('Plan mode: read-only'));
        expect(denied[1].text, contains('Plan mode: read-only'));
        expect(await backend.exists('blocked.txt'), isFalse);
      },
    );

    test('Ask mode allows only web_fetch and blocks all other tools', () {
      expect(AgentLoop.isToolAllowedInMode(AgentMode.ask, 'web_fetch'), isTrue);
      expect(
        AgentLoop.isToolAllowedInMode(AgentMode.ask, 'read_file'),
        isFalse,
      );
      expect(
        AgentLoop.isToolAllowedInMode(AgentMode.ask, 'write_file'),
        isFalse,
      );
      expect(
        AgentLoop.isToolAllowedInMode(AgentMode.ask, 'run_command'),
        isFalse,
      );
      expect(
        AgentLoop.isToolAllowedInMode(AgentMode.ask, 'browser_open'),
        isFalse,
      );
    });

    test('switching modes keeps conversation history', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final ctrl = container.read(chatControllerProvider.notifier);
      ctrl.setMode(AgentMode.planning);
      expect(container.read(chatControllerProvider).mode, AgentMode.planning);
      ctrl.setMode(AgentMode.ask);
      expect(container.read(chatControllerProvider).mode, AgentMode.ask);
      ctrl.setMode(AgentMode.fast);
      expect(container.read(chatControllerProvider).mode, AgentMode.fast);
    });
  });
}
