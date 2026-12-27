import 'dart:convert';
import 'dart:io';
import 'support/temp_dir.dart';
import 'package:dodroide/engine/agent_loop.dart';
import 'package:dodroide/engine/llm_router.dart';
import 'package:dodroide/engine/permission_evaluator.dart';
import 'package:dodroide/engine/rules_skills_loader.dart';
import 'package:dodroide/engine/tools/agent_tools.dart';
import 'package:dodroide/engine/tools/snapshot_manager.dart';
import 'package:dodroide/features/browser/browser_engine.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _ScriptedBrowserDriver implements BrowserAutomationDriver {
  final List<String> log = [];
  String _url = '';
  bool failNextClickOnce = false;

  @override
  Future<BrowserSnapshot> open(String url) async {
    _url = url;
    log.add('open:$url');
    return BrowserSnapshot(
      url: url,
      title: 'Google',
      elements: const [
        {'ref': 1, 'tag': 'textarea', 'label': 'Search'},
      ],
      visibleText: 'Google Search',
    );
  }

  @override
  Future<BrowserSnapshot> snapshot() async {
    log.add('snapshot:$_url');
    return BrowserSnapshot(url: _url, title: 'Snapshot');
  }

  @override
  Future<BrowserSnapshot> type({
    int? ref,
    String? selector,
    required String text,
    bool submit = false,
  }) async {
    log.add('type:$text:submit=$submit');
    if (text == 'daraz') {
      _url = 'https://www.google.com/search?q=daraz';
      return BrowserSnapshot(
        url: _url,
        title: 'daraz - Google Search',
        elements: const [
          {
            'ref': 1,
            'tag': 'a',
            'label': 'Daraz Online Shopping',
            'href': 'https://www.daraz.com.bd',
          },
        ],
      );
    }
    _url = 'https://www.daraz.com.bd/catalog/?q=$text';
    return BrowserSnapshot(
      url: _url,
      title: '$text - Daraz',
      visibleText:
          'Samsung Galaxy A15 - BDT 19,999 | Redmi Note 13 - BDT 22,500',
    );
  }

  @override
  Future<BrowserSnapshot> click({
    int? ref,
    String? selector,
    String? text,
  }) async {
    if (failNextClickOnce) {
      failNextClickOnce = false;
      throw StateError('Stale element ref');
    }
    log.add('click:${text ?? selector ?? '#$ref'}');
    _url = 'https://www.daraz.com.bd/';
    return BrowserSnapshot(
      url: _url,
      title: 'Daraz Online Shopping',
      elements: const [
        {'ref': 1, 'tag': 'input', 'label': 'Search in Daraz'},
      ],
    );
  }

  @override
  Future<BrowserSnapshot> pressKey(String key) async {
    log.add('key:$key');
    return snapshot();
  }

  @override
  Future<BrowserSnapshot> scroll({
    String direction = 'down',
    int pixels = 600,
  }) async {
    log.add('scroll:$direction');
    return snapshot();
  }

  @override
  Future<String> extract({String? query}) async {
    log.add('extract:${query ?? ''}');
    return 'URL: $_url\nExtracted items:\n'
        '- Samsung Galaxy A15 — BDT 19,999\n'
        '- Redmi Note 13 — BDT 22,500\n'
        '- Realme C67 — BDT 18,499';
  }
}

void main() {
  group('P0-7 Interactive Browser Agent Loop', () {
    test(
      'completes google -> daraz -> search mobile -> extract end-to-end without user input',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('dd_p07_');
        addTearDown(() async => deleteTempDir(tempDir));
        final backend = LocalFsStorageBackend(rootPath: tempDir.path);
        final driver = _ScriptedBrowserDriver();
        final tools = AgentTools(
          backend: backend,
          projectRelativeRoot: '',
          snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
          browserDriver: driver,
        );

        var turn = 0;
        final script = <Map<String, dynamic>>[
          {
            'tool': 'browser_open',
            'args': {'url': 'https://www.google.com'},
          },
          {
            'tool': 'browser_type',
            'args': {'ref': 1, 'text': 'daraz', 'submit': true},
          },
          {
            'tool': 'browser_click',
            'args': {'ref': 1, 'text': 'Daraz'},
          },
          {
            'tool': 'browser_type',
            'args': {'ref': 1, 'text': 'mobile', 'submit': true},
          },
          {
            'tool': 'browser_extract',
            'args': {'query': 'mobile'},
          },
        ];

        final client = MockClient((req) async {
          turn++;
          if (turn <= script.length) {
            final step = script[turn - 1];
            return http.Response(
              jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content': '',
                      'tool_calls': [
                        {
                          'id': 'bc_$turn',
                          'type': 'function',
                          'function': {
                            'name': step['tool'],
                            'arguments': jsonEncode(step['args']),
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
                  'message': {
                    'content':
                        'Found top mobiles on Daraz: Samsung Galaxy A15 (BDT 19,999), '
                        'Redmi Note 13 (BDT 22,500), and Realme C67 (BDT 18,499).',
                  },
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

        var askedUser = false;
        final events = <AgentLoopEvent>[];
        await loop.run(
          sessionId: 's_browser_e2e',
          mode: AgentMode.fast,
          providers: const [
            ProviderEndpoint(
              name: 'mock',
              baseUrl: 'https://mock.test/v1',
              model: 'm1',
            ),
          ],
          conversation: const [
            {
              'role': 'user',
              'content':
                  'open google and search daraz and go to daraz and search mobile',
            },
          ],
          requestApproval: (_, __, ___) async {
            askedUser = true;
            return false;
          },
          onEvent: events.add,
        );

        expect(askedUser, isFalse);
        expect(driver.log, [
          'open:https://www.google.com',
          'type:daraz:submit=true',
          'click:Daraz',
          'type:mobile:submit=true',
          'extract:mobile',
        ]);
        final assistantMsg = events
            .where((e) => e.type == 'assistant')
            .map((e) => e.text)
            .join('\n');
        expect(assistantMsg, contains('Samsung Galaxy A15'));
        expect(assistantMsg, contains('Redmi Note 13'));
      },
    );

    test('BrowserSnapshot surfaces captcha blocker for clean user handoff', () {
      const snap = BrowserSnapshot(
        url: 'https://www.google.com/sorry',
        title: 'Sorry',
        blocker: 'captcha',
      );
      expect(snap.hasBlocker, isTrue);
      expect(snap.toCompactText(), contains('BLOCKER: captcha'));
    });

    test(
      'browser_click returns retry hint error instead of crashing',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('dd_p07_err_');
        addTearDown(() async => deleteTempDir(tempDir));
        final backend = LocalFsStorageBackend(rootPath: tempDir.path);
        final driver = _ScriptedBrowserDriver()..failNextClickOnce = true;
        final tools = AgentTools(
          backend: backend,
          projectRelativeRoot: '',
          snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
          browserDriver: driver,
        );

        final res = await tools.execute('browser_click', {'ref': 9});
        expect(res, startsWith('Error: browser_click failed'));
        expect(res, contains('alternative ref'));
      },
    );
  });
}
