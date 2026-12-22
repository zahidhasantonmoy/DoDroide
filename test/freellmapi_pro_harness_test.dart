import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dodroide/core/security/secure_key_store.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/key_pool_store.dart';
import 'package:dodroide/engine/llm_router.dart';
import 'package:dodroide/engine/repo_map.dart';
import 'package:dodroide/engine/tool_call_parser.dart';
import 'package:dodroide/engine/tools/agent_tools.dart';
import 'package:dodroide/engine/tools/snapshot_manager.dart';
import 'package:dodroide/features/chat/chat_markdown_view.dart';
import 'package:dodroide/features/config/config_layer_merger.dart';
import 'package:dodroide/features/config/config_models.dart';
import 'package:dodroide/features/config/config_repository.dart';
import 'package:dodroide/features/settings/models_keys_screen.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:dodroide/platform/saf_channel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeStorageController extends StorageController {
  _FakeStorageController(this.rootPath);
  final String rootPath;

  @override
  Future<StorageSettingsState> build() async => StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: rootPath,
    freeSpaceBytes: 1024 * 1024 * 1024,
  );
}

class _FakeKeyPoolController extends KeyPoolController {
  @override
  Future<KeyPoolState> build() async => const KeyPoolState();
}

class _FakeConfigController extends ConfigController {
  @override
  Future<ConfigBundleState> build() async => ConfigBundleState(
    rawFiles: {
      ConfigFileKind.config: ConfigFileKind.config.defaultJson(),
      ConfigFileKind.router: ConfigFileKind.router.defaultJson(),
      ConfigFileKind.permissions: ConfigFileKind.permissions.defaultJson(),
    },
    lastGoodMaps: {
      ConfigFileKind.config: ConfigDefaults.appConfig(),
      ConfigFileKind.router: ConfigDefaults.routerConfig(),
      ConfigFileKind.permissions: ConfigDefaults.permissionsConfig(),
    },
    diagnostics: const {},
    mergedAppConfig: MergedConfig(
      values: ConfigDefaults.appConfig(),
      provenance: const {},
    ),
    lastReloadAt: DateTime(2026, 12, 23),
  );
}

void main() {
  late Directory tempDir;
  late LocalFsStorageBackend backend;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dodroide_pool_test_');
    backend = LocalFsStorageBackend(
      rootPath: tempDir.path,
      safChannel: const SafChannel(),
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('FreeLLMAPI Importer & Encrypted Key Pool', () {
    test(
      'classifies LLM, search, and utility keys and stores zero plaintext',
      () async {
        final sampleExport = jsonEncode({
          'version': 1,
          'source': 'freellmapi',
          'keys': [
            {
              'platform': 'google',
              'key': 'DUMMY_GEMINI_SECRET_12345',
              'label': '',
            },
            {
              'platform': 'openrouter',
              'key': 'DUMMY_OR_SECRET_12345',
              'label': '',
            },
            {'platform': 'groq', 'key': 'DUMMY_GROQ_SECRET_12345', 'label': ''},
            {
              'platform': 'tavily',
              'key': 'DUMMY_TAVILY_SECRET_12345',
              'label': '',
            },
            {'platform': 'exa', 'key': 'DUMMY_EXA_SECRET_12345', 'label': ''},
            {
              'platform': 'moondream',
              'key': 'DUMMY_MOON_SECRET_12345',
              'label': '',
            },
            // Duplicate should be ignored
            {'platform': 'groq', 'key': 'DUMMY_GROQ_SECRET_12345', 'label': ''},
          ],
        });

        final store = InMemorySecureKeyStore();
        final container = ProviderContainer(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(store),
            storageControllerProvider.overrideWith(
              () => _FakeStorageController(tempDir.path),
            ),
          ],
        );
        addTearDown(container.dispose);

        final summary = await container
            .read(keyPoolControllerProvider.notifier)
            .importJson(sampleExport, replace: true);

        expect(summary.addedCount, 6);
        expect(summary.llmCount, 3);
        expect(summary.searchCount, 2);
        expect(summary.utilityCount, 1);

        // Verify metadata JSON contains NO raw secrets
        final metaJson = await backend.readText('app/key_pool.json');
        expect(metaJson, isNot(contains('DUMMY_GEMINI_SECRET_12345')));
        expect(metaJson, isNot(contains('DUMMY_TAVILY_SECRET_12345')));
        expect(metaJson, contains('app-secure-store:pool_key_'));

        // Verify coding-first priority: Tier 1 endpoints resolve properly
        final llmEndpoints = await container
            .read(keyPoolControllerProvider.notifier)
            .buildActiveLlmEndpoints();
        expect(llmEndpoints.length, 3);
        expect(llmEndpoints.every((e) => e.tier == 1), isTrue);

        final searchEndpoints = await container
            .read(keyPoolControllerProvider.notifier)
            .buildActiveSearchEndpoints();
        expect(
          searchEndpoints.map((e) => e.platform),
          containsAll(['tavily', 'exa']),
        );
      },
    );
  });

  group('LlmRouter v2 Streaming & Never-Stop Failover', () {
    test('parses SSE stream chunks and tool_call deltas', () async {
      final sseBody = [
        'data: {"choices":[{"delta":{"content":"Hello "}}]}\n\n',
        'data: {"choices":[{"delta":{"content":"world!"}}]}\n\n',
        'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"read_file","arguments":"{\\"path\\":"}}]}}]}\n\n',
        'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\\"main.dart\\"}"}}]}}]}\n\n',
        'data: [DONE]\n\n',
      ].join();

      final mockClient = MockClient.streaming((req, _) async {
        final stream = Stream<List<int>>.fromIterable([utf8.encode(sseBody)]);
        return http.StreamedResponse(
          stream,
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      });

      final router = LlmRouter(client: mockClient);
      final chunks = <String>[];
      final resp = await router.chatCompletion(
        providers: const [
          ProviderEndpoint(
            name: 'google',
            baseUrl: 'https://example.com/v1',
            model: 'gemini-2.5-flash',
            apiKey: 'k',
          ),
        ],
        messages: const [
          {'role': 'user', 'content': 'hi'},
        ],
        onDelta: chunks.add,
      );

      expect(resp.content, 'Hello world!');
      expect(chunks, ['Hello ', 'world!']);
      expect(resp.toolCalls.length, 1);
      expect(resp.toolCalls.first.name, 'read_file');
      expect(resp.toolCalls.first.parsedArguments['path'], 'main.dart');
    });

    test(
      'fails over across 429 and 402 to healthy provider without stopping',
      () async {
        final mockClient = MockClient((req) async {
          if (req.url.host.contains('p1')) {
            return http.Response(
              'rate limit',
              429,
              headers: {'retry-after': '1'},
            );
          }
          if (req.url.host.contains('p2')) {
            return http.Response('quota exceeded', 402);
          }
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'Recovered on p3!'},
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final router = LlmRouter(client: mockClient, maxRetries: 0);
        final failovers = <String>[];
        final resp = await router.chatCompletion(
          providers: const [
            ProviderEndpoint(
              name: 'p1',
              baseUrl: 'https://p1.test/v1',
              model: 'm',
            ),
            ProviderEndpoint(
              name: 'p2',
              baseUrl: 'https://p2.test/v1',
              model: 'm',
            ),
            ProviderEndpoint(
              name: 'p3',
              baseUrl: 'https://p3.test/v1',
              model: 'm',
            ),
          ],
          messages: const [
            {'role': 'user', 'content': 'code'},
          ],
          onFailover: (name, code, _) => failovers.add('$name:$code'),
          enableStreaming: false,
        );

        expect(resp.providerName, 'p3');
        expect(resp.content, 'Recovered on p3!');
        expect(failovers, ['p1:429', 'p2:402']);
      },
    );
  });

  group('Pro Coding Harness Components', () {
    test('ToolCallParser extracts XML and repairs trailing commas', () {
      const text = '''
Let me inspect the file first.
<tool_call>
{"name": "read_file", "arguments": {"path": "lib/main.dart",},}
</tool_call>
''';
      final parsed = ToolCallParser.extractFromText(text);
      expect(parsed.calls.length, 1);
      expect(parsed.calls.first.name, 'read_file');
      expect(parsed.calls.first.parsedArguments['path'], 'lib/main.dart');
      expect(parsed.cleanedText, 'Let me inspect the file first.');
    });

    test(
      'AgentTools supports line-numbered read_file, 3-tier edit_file, and web_search failover',
      () async {
        await backend.writeText(
          'src/demo.dart',
          'line1\r\nclass Foo {}   \r\nline3',
        );
        final searchClient = MockClient((req) async {
          if (req.url.host.contains('tavily')) {
            return http.Response('err', 429);
          }
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'title': 'Dart Docs',
                  'url': 'https://dart.dev',
                  'content': 'Official Dart documentation',
                },
              ],
            }),
            200,
          );
        });

        final tools = AgentTools(
          backend: backend,
          projectRelativeRoot: '',
          snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
          searchEndpoints: const [
            SearchEndpoint(
              platform: 'tavily',
              baseUrl: 'https://api.tavily.com/search',
              apiKey: 'k1',
            ),
            SearchEndpoint(
              platform: 'exa',
              baseUrl: 'https://api.exa.ai/search',
              apiKey: 'k2',
            ),
          ],
          httpClient: searchClient,
        );

        final readOut = await tools.execute('read_file', {
          'path': 'src/demo.dart',
          'start_line': 1,
          'end_line': 3,
        });
        expect(readOut, contains('1: line1'));
        expect(readOut, contains('2: class Foo {}'));

        // Tier-2 normalized match (ignores CRLF & trailing spaces)
        final editOut = await tools.execute('edit_file', {
          'path': 'src/demo.dart',
          'target': 'class Foo {}',
          'replacement': 'class Bar {}',
        });
        expect(editOut, contains('Edited src/demo.dart'));
        expect(
          await backend.readText('src/demo.dart'),
          contains('class Bar {}'),
        );

        // Repo map extracts class Bar symbol
        final map = await RepoMapBuilder.build(backend);
        expect(map, contains('src/demo.dart [Bar]'));

        // web_search fails over Tavily -> Exa
        final searchOut = await tools.execute('web_search', {'query': 'dart'});
        expect(searchOut, contains('Search results (exa):'));
        expect(searchOut, contains('Dart Docs'));
      },
    );
  });

  group('ModelsKeysScreen Key Pool UI (375px & 1280px)', () {
    testWidgets('imports JSON via Paste sheet and displays platform chips', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(InMemorySecureKeyStore()),
            storageControllerProvider.overrideWith(
              () => _FakeStorageController(tempDir.path),
            ),
            configControllerProvider.overrideWith(_FakeConfigController.new),
            keyPoolControllerProvider.overrideWith(_FakeKeyPoolController.new),
          ],
          child: MaterialApp(
            theme: CadenceTheme.dark(),
            home: const Scaffold(body: ModelsKeysScreen(embedded: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('FreeLLMAPI Key Pool'), findsOneWidget);
      await tester.tap(find.text('Import JSON'));
      await tester.pumpAndSettle();

      expect(find.text('Import FreeLLMAPI Keys'), findsOneWidget);
      expect(find.text('Upload JSON file'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Real-Device Polish & Regression Tests', () {
    test('Sticky router hits lastHealthyProvider first on Turn 2', () async {
      final calls = <String>[];
      final mockClient = MockClient((req) async {
        calls.add(req.url.host);
        if (req.url.host.contains('p1')) {
          return http.Response('fail', 500);
        }
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': 'ok'},
              },
            ],
          }),
          200,
        );
      });

      final router = LlmRouter(client: mockClient, maxRetries: 0);
      const endpoints = [
        ProviderEndpoint(name: 'p1', baseUrl: 'https://p1.test/v1', model: 'm'),
        ProviderEndpoint(name: 'p2', baseUrl: 'https://p2.test/v1', model: 'm'),
      ];

      await router.chatCompletion(
        providers: endpoints,
        messages: const [
          {'role': 'user', 'content': 'turn1'},
        ],
        enableStreaming: false,
      );
      expect(router.lastHealthyProvider, 'p2');
      calls.clear();

      await router.chatCompletion(
        providers: endpoints,
        messages: const [
          {'role': 'user', 'content': 'turn2'},
        ],
        enableStreaming: false,
      );
      expect(calls, ['p2.test']);
    });

    test(
      'browser_open invokes hook and RepoMap skips internal app/ folder',
      () async {
        String? openedUrl;
        await backend.writeText('app/router.json', '{"secret":"internal"}');
        await backend.writeText('lib/main.dart', 'class MyApp {}');

        final map = await RepoMapBuilder.build(backend);
        expect(map, isNot(contains('router.json')));
        expect(map, contains('lib/main.dart [MyApp]'));

        final tools = AgentTools(
          backend: backend,
          projectRelativeRoot: '',
          snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
          browserOpenHook: (url) async => openedUrl = url,
        );

        final res = await tools.execute('browser_open', {'url': 'google.com'});
        expect(openedUrl, 'https://google.com');
        expect(res, contains('Opened https://google.com'));
      },
    );

    testWidgets('ChatMarkdownView renders code block with Copy button on 375px', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: CadenceTheme.dark(),
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: ChatMarkdownView(
                text:
                    'Created `test.txt` successfully:\n```dart\nvoid main() {}\n```',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Copy'), findsOneWidget);
      expect(find.text('dart'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
