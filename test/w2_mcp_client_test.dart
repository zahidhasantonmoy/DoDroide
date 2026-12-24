import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dodroide/engine/agent_mode.dart';
import 'package:dodroide/engine/engine_auth.dart';
import 'package:dodroide/engine/engine_server.dart';
import 'package:dodroide/engine/mcp/mcp_client.dart';
import 'package:dodroide/engine/mcp/mcp_loopback_server.dart';
import 'package:dodroide/engine/mcp/mcp_manager.dart';
import 'package:dodroide/engine/mcp/mcp_protocol.dart';
import 'package:dodroide/engine/mcp/mcp_server_config.dart';
import 'package:dodroide/engine/mcp/mcp_tool_provider.dart';
import 'package:dodroide/engine/mcp/mcp_transport.dart';
import 'package:dodroide/engine/permission_evaluator.dart';
import 'package:dodroide/engine/tools/builtin_tools.dart';
import 'package:dodroide/engine/tools/snapshot_manager.dart';
import 'package:dodroide/engine/tools/tool_provider.dart';
import 'package:dodroide/engine/tools/tool_registry.dart';
import 'package:dodroide/features/config/config_models.dart';
import 'package:dodroide/features/config/config_validator.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:flutter_test/flutter_test.dart';

/// An in-memory transport that answers like a real MCP server, and counts how
/// often each method was called so schema caching can be asserted.
class FakeTransport extends McpTransport {
  FakeTransport({
    this.tools = const [],
    this.failConnect = false,
    this.stallInitialize = false,
    this.pages,
  });

  final List<Map<String, dynamic>> tools;
  final bool failConnect;
  final bool stallInitialize;

  /// When set, `tools/list` answers these pages in order using `nextCursor`.
  final List<List<Map<String, dynamic>>>? pages;

  final StreamController<Map<String, dynamic>> _controller =
      StreamController<Map<String, dynamic>>.broadcast();
  final Map<String, int> callCounts = <String, int>{};
  final List<Map<String, dynamic>> sent = [];

  bool closed = false;
  bool connected = false;
  String? _lastError;

  @override
  Stream<Map<String, dynamic>> get incoming => _controller.stream;

  @override
  String? get lastError => _lastError;

  @override
  Future<void> connect() async {
    if (failConnect) {
      _lastError = 'spawn failed: no such file';
      throw const ProcessException('fake-server', [], 'no such file', 2);
    }
    connected = true;
  }

  @override
  Future<void> send(Map<String, dynamic> message) async {
    sent.add(message);
    final method = message['method'] as String?;
    if (method != null) {
      callCounts[method] = (callCounts[method] ?? 0) + 1;
    }
    final id = message['id'];
    if (id == null) return; // notification

    if (method == McpProtocol.methodInitialize) {
      if (stallInitialize) return; // never answers — exercises the timeout
      _reply(
        McpProtocol.result(id, {
          'protocolVersion': McpProtocol.protocolVersion,
          'serverInfo': {'name': 'fake', 'version': '0.1'},
        }),
      );
      return;
    }

    if (method == McpProtocol.methodToolsList) {
      final allPages = pages;
      if (allPages != null) {
        final cursor = (message['params'] as Map?)?['cursor'] as String?;
        final index = cursor == null ? 0 : int.parse(cursor);
        final isLast = index >= allPages.length - 1;
        _reply(
          McpProtocol.result(id, {
            'tools': allPages[index],
            if (!isLast) 'nextCursor': '${index + 1}',
          }),
        );
        return;
      }
      _reply(McpProtocol.result(id, {'tools': tools}));
      return;
    }

    if (method == McpProtocol.methodToolsCall) {
      final params = Map<String, dynamic>.from(
        (message['params'] as Map?) ?? const {},
      );
      final name = params['name'];
      if (name == 'boom') {
        _reply(
          McpProtocol.error(id, McpProtocol.invalidParams, 'tool exploded'),
        );
        return;
      }
      _reply(
        McpProtocol.result(id, {
          'content': [
            {'type': 'text', 'text': 'called $name with ${params['arguments']}'},
          ],
        }),
      );
      return;
    }

    _reply(McpProtocol.error(id, McpProtocol.methodNotFound, 'nope'));
  }

  void _reply(Map<String, dynamic> message) {
    scheduleMicrotask(() {
      if (!_controller.isClosed) _controller.add(message);
    });
  }

  /// Simulates the server process dying.
  void killServer() {
    _lastError = 'process exited with code 1';
    if (!_controller.isClosed) _controller.close();
  }

  @override
  Future<void> close() async {
    closed = true;
    if (!_controller.isClosed) await _controller.close();
  }
}

/// MCP providers ignore the tool context entirely; this supplies the minimum
/// a [ToolContext] needs so their execute path can be driven directly.
class _StubBackend extends StorageBackend {
  @override
  Future<void> ensureDirectory(String relativePath) async {}
  @override
  Future<List<StorageEntry>> listEntries(String relativePath) async => const [];
  @override
  Future<Uint8List> readBytes(String relativePath) async => Uint8List(0);
  @override
  Future<void> writeBytes(String relativePath, Uint8List bytes) async {}
  @override
  Future<bool> deletePath(String relativePath) async => false;
  @override
  Future<void> movePath(String fromPath, String toPath) async {}
  @override
  Future<bool> exists(String relativePath) async => false;
  @override
  Future<int> getFreeSpaceBytes() async => 0;
}

ToolContext _nullContext() {
  final backend = _StubBackend();
  return ToolContext(
    backend: backend,
    projectRelativeRoot: '',
    snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
  );
}

Map<String, dynamic> _tool(String name, String description) => {
  'name': name,
  'description': description,
  'inputSchema': {
    'type': 'object',
    'properties': {
      'text': {'type': 'string'},
    },
    'required': ['text'],
  },
};

void main() {
  group('W2 · config parsing', () {
    test('accepts one entry per transport', () {
      final parsed = McpServerConfig.parseAll({
        'servers': [
          {'name': 'local', 'transport': 'stdio', 'command': 'node'},
          {'name': 'remote', 'transport': 'http', 'url': 'https://x.test/mcp'},
          {'name': 'evented', 'transport': 'sse', 'url': 'https://x.test/sse'},
          {'name': 'socket', 'transport': 'websocket', 'url': 'wss://x.test'},
        ],
      });

      expect(parsed.errors, isEmpty);
      expect(parsed.servers.map((s) => s.transport), <McpTransportKind>[
        McpTransportKind.stdio,
        McpTransportKind.http,
        McpTransportKind.sse,
        McpTransportKind.websocket,
      ]);
    });

    test('reports every unusable entry with a reason', () {
      final parsed = McpServerConfig.parseAll({
        'servers': [
          {'transport': 'stdio', 'command': 'node'},
          {'name': 'bad transport', 'transport': 'http', 'url': 'https://a.b'},
          {'name': 'nocmd', 'transport': 'stdio'},
          {'name': 'nourl', 'transport': 'http'},
          {'name': 'badscheme', 'transport': 'http', 'url': 'ftp://a.b'},
          {'name': 'dupe', 'transport': 'http', 'url': 'https://a.b'},
          {'name': 'dupe', 'transport': 'http', 'url': 'https://a.b'},
          'not-an-object',
        ],
      });

      expect(parsed.servers.map((s) => s.name), equals(['dupe']));
      expect(parsed.errors, hasLength(7));
      expect(parsed.errors[0], contains('missing "name"'));
      expect(parsed.errors[1], contains('1-40 chars'));
      expect(parsed.errors[2], contains('requires "command"'));
      expect(parsed.errors[3], contains('requires "url"'));
      expect(parsed.errors[4], contains('http, https, ws or wss'));
      expect(parsed.errors[5], contains('duplicate'));
      expect(parsed.errors[6], contains('non-object'));
    });

    test('enabled defaults to true and round-trips through JSON', () {
      final parsed = McpServerConfig.tryParse({
        'name': 'x',
        'transport': 'stdio',
        'command': 'sh',
        'args': ['-c', 'server'],
        'env': {'TOKEN': 'abc'},
      }).config!;

      expect(parsed.enabled, isTrue);
      expect(parsed.endpointLabel, equals('sh -c server'));
      final reparsed = McpServerConfig.tryParse(parsed.toJson()).config!;
      expect(reparsed.command, equals('sh'));
      expect(reparsed.args, equals(['-c', 'server']));
      expect(reparsed.env, equals({'TOKEN': 'abc'}));
    });

    test('the shipped default mcp.json validates and holds the test server', () {
      final result = ConfigValidator.validate(
        ConfigFileKind.mcp,
        ConfigFileKind.mcp.defaultJson(),
      );
      expect(result.isValid, isTrue);
      expect(result.diagnostics, isEmpty);

      final parsed = McpServerConfig.parseAll(ConfigDefaults.mcpConfig());
      expect(parsed.servers.single.name, equals(McpLoopbackServer.serverName));
      expect(parsed.servers.single.enabled, isFalse);
    });

    test('the validator flags a broken servers entry', () {
      final result = ConfigValidator.validate(
        ConfigFileKind.mcp,
        '{"configVersion":1,"servers":[{"name":"x","transport":"telnet"}]}',
      );
      expect(result.isValid, isFalse);
      expect(
        result.diagnostics.first.message,
        contains('stdio, http, sse or websocket'),
      );
    });
  });

  group('W2 · client handshake and tool discovery', () {
    test('initialize completes and records serverInfo', () async {
      final transport = FakeTransport(tools: [_tool('echo', 'Echo text')]);
      final client = McpClient(transport: transport);

      await client.initialize();

      expect(client.isInitialized, isTrue);
      expect(client.serverInfo?['name'], equals('fake'));
      expect(
        transport.callCounts[McpProtocol.methodInitialized],
        equals(1),
        reason: 'the initialized notification must be sent',
      );
      await client.dispose();
      expect(transport.closed, isTrue);
    });

    test('listTools follows nextCursor pagination', () async {
      final transport = FakeTransport(
        pages: [
          [_tool('a', 'first')],
          [_tool('b', 'second')],
          [_tool('c', 'third')],
        ],
      );
      final client = McpClient(transport: transport);
      await client.initialize();

      final tools = await client.listTools();

      expect(tools.map((t) => t.name), equals(['a', 'b', 'c']));
      expect(transport.callCounts[McpProtocol.methodToolsList], equals(3));
      await client.dispose();
    });

    test('a missing inputSchema is normalized to a valid object', () async {
      final transport = FakeTransport(
        tools: const [
          {'name': 'bare', 'description': 'no schema'},
        ],
      );
      final client = McpClient(transport: transport);
      await client.initialize();

      final tool = (await client.listTools()).single;

      expect(tool.inputSchema['type'], equals('object'));
      expect(tool.inputSchema['properties'], isA<Map>());
      expect(tool.inputSchema['required'], isA<List>());
      await client.dispose();
    });

    test('a JSON-RPC error surfaces as McpRpcException', () async {
      final transport = FakeTransport(tools: [_tool('boom', 'fails')]);
      final client = McpClient(transport: transport);
      await client.initialize();

      await expectLater(
        client.callTool('boom', const {}),
        throwsA(
          isA<McpRpcException>()
              .having((e) => e.code, 'code', McpProtocol.invalidParams)
              .having((e) => e.message, 'message', 'tool exploded'),
        ),
      );
      await client.dispose();
    });

    test('a stalled handshake times out instead of hanging', () async {
      final transport = FakeTransport(stallInitialize: true);
      final client = McpClient(
        transport: transport,
        connectTimeout: const Duration(milliseconds: 150),
      );

      await expectLater(
        client.initialize(),
        throwsA(isA<TimeoutException>()),
      );
      await client.dispose();
    });

    test('a dead connection fails pending calls rather than hanging', () async {
      final transport = FakeTransport(tools: [_tool('slow', 'never answers')]);
      final client = McpClient(transport: transport);
      await client.initialize();

      final pending = client.callTool('slow', const {});
      transport.killServer();

      await expectLater(pending, throwsA(isA<StateError>()));
      await client.dispose();
    });
  });

  group('W2 · result flattening', () {
    test('text content is joined', () {
      expect(
        flattenToolResult({
          'content': [
            {'type': 'text', 'text': 'line one'},
            {'type': 'text', 'text': 'line two'},
          ],
        }),
        equals('line one\nline two'),
      );
    });

    test('isError is prefixed so the loop recognises a failure', () {
      expect(
        flattenToolResult({
          'isError': true,
          'content': [
            {'type': 'text', 'text': 'bad input'},
          ],
        }),
        equals('Error: bad input'),
      );
    });

    test('empty content is reported, not returned blank', () {
      expect(
        flattenToolResult(const {'content': []}),
        equals('(tool returned no content)'),
      );
    });

    test('image and resource parts are summarized', () {
      final out = flattenToolResult({
        'content': [
          {'type': 'image', 'mimeType': 'image/png', 'data': 'AAAA'},
          {
            'type': 'resource',
            'resource': {'uri': 'file://x', 'text': 'resource body'},
          },
        ],
      });
      expect(out, contains('[image image/png'));
      expect(out, contains('resource body'));
    });
  });

  group('W2 · registry naming', () {
    test('tools are mounted under an API-legal mcp__ name', () {
      expect(
        McpToolProvider.qualifiedName('dodroide-test', 'get_time'),
        equals('mcp__dodroide-test__get_time'),
      );
      expect(
        McpToolProvider.qualifiedName('my server', 'do:thing'),
        equals('mcp__my_server__do_thing'),
      );
    });

    test('a very long pair is clipped to the 64-char API limit', () {
      final name = McpToolProvider.qualifiedName('s' * 40, 't' * 40);
      expect(name.length, equals(64));
    });
  });

  group('W2 · manager mounts and unmounts tools', () {
    late ToolRegistry registry;
    late McpManager manager;
    late Map<String, FakeTransport> transports;

    setUp(() {
      registry = ToolRegistry(onLog: (_) {})
        ..registerAll(BuiltinTools.providers());
      transports = {};
      manager = McpManager(registry: registry, onLog: (_, {error}) {});
    });

    tearDown(() async {
      await manager.dispose();
    });

    /// Replaces real transports with fakes keyed by server name.
    McpManager buildManager(Map<String, FakeTransport> fakes) {
      transports = fakes;
      return McpManager(
        registry: registry,
        onLog: (_, {error}) {},
        transportFactory: (config) => fakes[config.name]!,
      );
    }

    test('connecting registers every tool, disabling removes them', () async {
      manager = buildManager({
        'srv': FakeTransport(
          tools: [_tool('echo', 'Echo text'), _tool('get_time', 'Time')],
        ),
      });

      const config = McpServerConfig(
        name: 'srv',
        transport: McpTransportKind.http,
        url: 'https://x.test/mcp',
      );
      await manager.syncFromConfig(const [config]);
      await pumpEventQueue();

      expect(manager.serverState('srv')!.status, McpServerStatus.connected);
      expect(registry.contains('mcp__srv__echo'), isTrue);
      expect(registry.contains('mcp__srv__get_time'), isTrue);
      expect(
        registry
            .getTools(AgentMode.fast)
            .map((p) => p.name)
            .where((n) => n.startsWith('mcp__')),
        hasLength(2),
      );

      // Plan and Ask mode must not see MCP tools.
      expect(
        registry.getTools(AgentMode.planning).any((p) => p is McpToolProvider),
        isFalse,
      );
      expect(
        registry.getTools(AgentMode.ask).any((p) => p is McpToolProvider),
        isFalse,
      );

      await manager.syncFromConfig([config.copyWith(enabled: false)]);
      await pumpEventQueue();

      expect(manager.serverState('srv')!.status, McpServerStatus.disabled);
      expect(registry.contains('mcp__srv__echo'), isFalse);
      expect(registry.contains('mcp__srv__get_time'), isFalse);
      expect(transports['srv']!.closed, isTrue);
    });

    test('removing a server from the config tears it down', () async {
      manager = buildManager({'srv': FakeTransport(tools: [_tool('echo', 'e')])});
      await manager.syncFromConfig(const [
        McpServerConfig(
          name: 'srv',
          transport: McpTransportKind.http,
          url: 'https://x.test/mcp',
        ),
      ]);
      await pumpEventQueue();
      expect(registry.contains('mcp__srv__echo'), isTrue);

      await manager.syncFromConfig(const []);
      await pumpEventQueue();

      expect(manager.servers, isEmpty);
      expect(registry.contains('mcp__srv__echo'), isFalse);
    });

    test('a failed handshake reports an error and mounts nothing', () async {
      manager = buildManager({'srv': FakeTransport(failConnect: true)});

      await manager.syncFromConfig(const [
        McpServerConfig(
          name: 'srv',
          transport: McpTransportKind.stdio,
          command: 'does-not-exist',
        ),
      ]);
      await pumpEventQueue();

      final state = manager.serverState('srv')!;
      expect(state.status, McpServerStatus.error);
      expect(state.lastError, contains('no such file'));
      expect(state.tools, isEmpty);
      expect(manager.hasErrorServer, isTrue);
      expect(
        registry.getTools(AgentMode.fast).any((p) => p is McpToolProvider),
        isFalse,
      );
    });

    test('a call to a down server returns a message, never throws', () async {
      manager = buildManager({'srv': FakeTransport(failConnect: true)});
      await manager.syncFromConfig(const [
        McpServerConfig(
          name: 'srv',
          transport: McpTransportKind.stdio,
          command: 'nope',
        ),
      ]);
      await pumpEventQueue();

      // The tool is not mounted at all, so build one pointed at the dead server
      // to prove the invoker's own failure path.
      final provider = McpToolProvider(
        serverName: 'srv',
        descriptor: const McpToolDescriptor(
          name: 'echo',
          description: 'e',
          inputSchema: {'type': 'object'},
        ),
        invoker: (_, _) async =>
            throw TimeoutException('no response', const Duration(seconds: 1)),
      );

      final out = await provider.execute(const {}, _nullContext());
      expect(out, startsWith('Error:'));
      expect(out, contains('timed out'));
    });

    test('schemas are fetched once per connection, not per turn', () async {
      final fake = FakeTransport(tools: [_tool('echo', 'Echo text')]);
      manager = buildManager({'srv': fake});
      await manager.syncFromConfig(const [
        McpServerConfig(
          name: 'srv',
          transport: McpTransportKind.http,
          url: 'https://x.test/mcp',
        ),
      ]);
      await pumpEventQueue();

      for (var turn = 0; turn < 3; turn++) {
        registry.schemasFor(AgentMode.fast);
      }

      expect(fake.callCounts[McpProtocol.methodToolsList], equals(1));
    });

    test('reconnect clears the error and re-mounts tools', () async {
      final fake = FakeTransport(tools: [_tool('echo', 'Echo text')]);
      manager = buildManager({'srv': fake});
      const config = McpServerConfig(
        name: 'srv',
        transport: McpTransportKind.http,
        url: 'https://x.test/mcp',
      );
      await manager.syncFromConfig(const [config]);
      await pumpEventQueue();
      expect(registry.contains('mcp__srv__echo'), isTrue);

      await manager.disconnect('srv');
      expect(registry.contains('mcp__srv__echo'), isFalse);
      expect(manager.serverState('srv')!.status, McpServerStatus.idle);

      // A fresh transport stands in for the restarted server.
      transports['srv'] = FakeTransport(tools: [_tool('echo', 'Echo text')]);
      await manager.reconnect('srv');
      await pumpEventQueue();

      expect(manager.serverState('srv')!.status, McpServerStatus.connected);
      expect(manager.serverState('srv')!.lastError, isNull);
      expect(registry.contains('mcp__srv__echo'), isTrue);
    });
  });

  group('W2 · permission gate', () {
    test('MCP tools default to ask', () {
      final evaluator = PermissionEvaluator.fromConfig(
        ConfigDefaults.permissionsConfig(),
      );
      expect(
        evaluator.evaluate('mcp__srv__echo', const {}, mcpServerName: 'srv'),
        equals(ToolPermissionDecision.ask),
      );
    });

    test('a per-server rule overrides the default', () {
      final evaluator = PermissionEvaluator.fromConfig({
        'preset': 'askRisky',
        'mcp': {
          'default': 'deny',
          'servers': {'trusted': 'allow', 'risky': 'deny'},
        },
      });

      expect(
        evaluator.evaluate('mcp__trusted__x', const {}, mcpServerName: 'trusted'),
        equals(ToolPermissionDecision.allow),
      );
      expect(
        evaluator.evaluate('mcp__risky__x', const {}, mcpServerName: 'risky'),
        equals(ToolPermissionDecision.deny),
      );
      expect(
        evaluator.evaluate('mcp__other__x', const {}, mcpServerName: 'other'),
        equals(ToolPermissionDecision.deny),
      );
    });

    test('a per-tool rule beats the server rule', () {
      final evaluator = PermissionEvaluator.fromConfig({
        'tools': {'mcp__trusted__danger': 'deny'},
        'mcp': {
          'servers': {'trusted': 'allow'},
        },
      });

      expect(
        evaluator.evaluate(
          'mcp__trusted__danger',
          const {},
          mcpServerName: 'trusted',
        ),
        equals(ToolPermissionDecision.deny),
      );
      expect(
        evaluator.evaluate(
          'mcp__trusted__safe',
          const {},
          mcpServerName: 'trusted',
        ),
        equals(ToolPermissionDecision.allow),
      );
    });

    test('askAll never lets an MCP tool through unattended', () {
      final evaluator = PermissionEvaluator.fromConfig({
        'preset': 'askAll',
        'mcp': {
          'default': 'allow',
          'servers': {'trusted': 'allow'},
        },
      });

      expect(
        evaluator.evaluate('mcp__trusted__x', const {}, mcpServerName: 'trusted'),
        equals(ToolPermissionDecision.ask),
      );
      expect(
        evaluator.evaluate('mcp__other__x', const {}, mcpServerName: 'other'),
        equals(ToolPermissionDecision.ask),
      );
    });

    test('built-in tool decisions are unchanged', () {
      final evaluator = PermissionEvaluator.fromConfig(
        ConfigDefaults.permissionsConfig(),
      );
      expect(
        evaluator.evaluate('read_file', const {}),
        equals(ToolPermissionDecision.allow),
      );
      expect(
        evaluator.evaluate('write_file', const {}),
        equals(ToolPermissionDecision.ask),
      );
      expect(
        evaluator.evaluate('run_command', const {'command': 'rm -rf /'}),
        equals(ToolPermissionDecision.deny),
      );
    });
  });

  group('W2 · built-in test server over real loopback HTTP', () {
    late EngineServer server;
    late int port;
    late EngineAuth auth;

    setUp(() async {
      auth = EngineAuth.generate();
      server = EngineServer(auth: auth, preferredPort: 0);
      port = await server.start();
    });

    tearDown(() async {
      await server.dispose();
    });

    McpServerConfig configFor(int boundPort) => McpServerConfig(
      name: McpLoopbackServer.serverName,
      transport: McpTransportKind.http,
      url: 'http://127.0.0.1:$boundPort${McpLoopbackServer.routePath}',
    );

    test('a full handshake, list and call round trip works', () async {
      final client = McpClient(
        transport: McpTransport.forConfig(
          configFor(port),
          extraHeaders: {EngineAuth.tokenHeader: auth.token},
        ),
      );

      await client.initialize();
      expect(
        client.serverInfo?['name'],
        equals(McpLoopbackServer.serverName),
      );

      final tools = await client.listTools();
      expect(tools.map((t) => t.name), equals(['echo', 'get_time']));
      expect(tools.first.description, contains('Echo text'));

      expect(
        await client.callTool('echo', const {'text': 'hello mcp'}),
        equals('hello mcp'),
      );
      expect(await client.callTool('get_time', const {'timezone': 'utc'}),
          contains('UTC'));
      expect(
        await client.callTool('echo', const {'text': ''}),
        startsWith('Error:'),
      );

      await client.dispose();
    });

    test('an unknown tool answers a JSON-RPC error', () async {
      final client = McpClient(
        transport: McpTransport.forConfig(
          configFor(port),
          extraHeaders: {EngineAuth.tokenHeader: auth.token},
        ),
      );
      await client.initialize();

      await expectLater(
        client.callTool('nope', const {}),
        throwsA(
          isA<McpRpcException>().having(
            (e) => e.message,
            'message',
            contains('Available: echo, get_time'),
          ),
        ),
      );
      await client.dispose();
    });

    test('the endpoint requires the engine token', () async {
      final response = await HttpClient()
          .postUrl(
            Uri.parse('http://127.0.0.1:$port${McpLoopbackServer.routePath}'),
          )
          .then((req) {
            req.headers.contentType = ContentType.json;
            req.write(
              jsonEncode(
                McpProtocol.request(1, McpProtocol.methodInitialize, const {}),
              ),
            );
            return req.close();
          });

      expect(response.statusCode, equals(401));
      await response.drain<void>();
    });

    test('stopping the server turns tool calls into a clear error', () async {
      final registry = ToolRegistry(onLog: (_) {})
        ..registerAll(BuiltinTools.providers());
      final manager = McpManager(
        registry: registry,
        onLog: (_, {error}) {},
        authHeaders: {EngineAuth.tokenHeader: auth.token},
        connectTimeout: const Duration(seconds: 5),
      );
      addTearDown(manager.dispose);

      await manager.syncFromConfig([configFor(port)]);
      await pumpEventQueue();
      expect(
        manager.serverState(McpLoopbackServer.serverName)!.status,
        McpServerStatus.connected,
      );
      expect(
        registry.contains('mcp__dodroide-test__echo'),
        isTrue,
      );

      // Kill the server the way the MCP tab's Stop action does.
      server.mcpLoopback.stopForTest();

      final provider =
          registry.lookup('mcp__dodroide-test__echo') as McpToolProvider;
      final out = await provider.execute(const {'text': 'hi'}, _nullContext());
      expect(out, startsWith('Error:'));
      expect(
        manager.serverState(McpLoopbackServer.serverName)!.status,
        McpServerStatus.error,
      );

      // Recovery: restart and retry, exactly as the watchdog tick does.
      server.mcpLoopback.start();
      await manager.retryUnhealthy();
      await pumpEventQueue();

      expect(
        manager.serverState(McpLoopbackServer.serverName)!.status,
        McpServerStatus.connected,
      );
      expect(registry.contains('mcp__dodroide-test__echo'), isTrue);
    });
  });
}
