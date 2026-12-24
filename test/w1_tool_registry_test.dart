import 'dart:typed_data';

import 'package:dodroide/engine/agent_loop.dart';
import 'package:dodroide/engine/tools/agent_tools.dart';
import 'package:dodroide/engine/tools/builtin_tools.dart';
import 'package:dodroide/engine/tools/snapshot_manager.dart';
import 'package:dodroide/engine/tools/tool_provider.dart';
import 'package:dodroide/engine/tools/tool_registry.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Minimal in-memory backend so registry tests need no device or filesystem.
class _MemoryBackend extends StorageBackend {
  final Map<String, String> files = {};

  @override
  Future<void> ensureDirectory(String relativePath) async {}

  @override
  Future<List<StorageEntry>> listEntries(String relativePath) async => const [];

  @override
  Future<Uint8List> readBytes(String relativePath) async {
    final text = files[relativePath];
    if (text == null) throw StateError('missing $relativePath');
    return Uint8List.fromList(text.codeUnits);
  }

  @override
  Future<void> writeBytes(String relativePath, Uint8List bytes) async {
    files[relativePath] = String.fromCharCodes(bytes);
  }

  @override
  Future<bool> deletePath(String relativePath) async =>
      files.remove(relativePath) != null;

  @override
  Future<void> movePath(String fromPath, String toPath) async {}

  @override
  Future<bool> exists(String relativePath) async =>
      files.containsKey(relativePath);

  @override
  Future<int> getFreeSpaceBytes() async => 1 << 30;
}

class _CountingProvider extends ToolProvider {
  _CountingProvider(this.name, {this.surface = ToolSurface.readOnly});

  @override
  final String name;
  @override
  final ToolSurface surface;

  int unloadCount = 0;

  @override
  String get description => 'counting $name';

  @override
  Map<String, dynamic> get parametersSchema => {
    'type': 'object',
    'properties': <String, dynamic>{},
    'required': <String>[],
  };

  @override
  Future<String> execute(Map<String, dynamic> args, ToolContext ctx) async =>
      'ran $name';

  @override
  Future<void> onUnload() async {
    unloadCount++;
  }
}

class _ThrowingProvider extends _CountingProvider {
  _ThrowingProvider(super.name);

  @override
  Future<void> onUnload() async {
    unloadCount++;
    throw StateError('cleanup exploded');
  }
}

ToolContext _context(_MemoryBackend backend) => ToolContext(
  backend: backend,
  projectRelativeRoot: '',
  snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
);

void main() {
  group('W1 · ToolRegistry derives the historical mode surfaces', () {
    late ToolRegistry registry;

    setUp(() {
      registry = ToolRegistry(onLog: (_) {})
        ..registerAll(BuiltinTools.providers());
    });

    test('Plan mode surface equals AgentLoop.planReadOnlyTools exactly', () {
      final derived = registry
          .getTools(AgentMode.planning)
          .map((p) => p.name)
          .toSet();
      expect(derived, equals(AgentLoop.planReadOnlyTools));
    });

    test('Ask mode surface equals AgentLoop.askAllowedTools exactly', () {
      final derived = registry
          .getTools(AgentMode.ask)
          .map((p) => p.name)
          .toSet();
      expect(derived, equals(AgentLoop.askAllowedTools));
    });

    test('Fast mode exposes every registered tool', () {
      expect(
        registry.getTools(AgentMode.fast).length,
        equals(BuiltinTools.providers().length),
      );
    });

    test('mutating tools are blocked in Plan mode, as before', () {
      for (final name in const [
        'write_file',
        'edit_file',
        'run_command',
        'browser_click',
        'browser_type',
        'browser_press_key',
      ]) {
        expect(
          registry.isAllowedInMode(AgentMode.planning, name),
          isFalse,
          reason: '$name must stay blocked in Plan mode',
        );
        expect(registry.isAllowedInMode(AgentMode.fast, name), isTrue);
      }
    });

    test('an unknown tool name still passes the gate only in Fast mode', () {
      expect(registry.isAllowedInMode(AgentMode.fast, 'invented_tool'), isTrue);
      expect(
        registry.isAllowedInMode(AgentMode.planning, 'invented_tool'),
        isFalse,
      );
      expect(registry.isAllowedInMode(AgentMode.ask, 'invented_tool'), isFalse);
    });

    test('AgentLoop.isToolAllowedInMode matches the registry', () {
      for (final name in BuiltinTools.providers().map((p) => p.name)) {
        for (final mode in AgentMode.values) {
          expect(
            AgentLoop.isToolAllowedInMode(mode, name),
            equals(registry.isAllowedInMode(mode, name)),
            reason: '$name in ${mode.name}',
          );
        }
      }
    });
  });

  group('W1 · schemas are unchanged by the refactor', () {
    test('registry Fast schemas equal the legacy AgentTools.schemas()', () {
      final registry = ToolRegistry(onLog: (_) {})
        ..registerAll(BuiltinTools.providers());
      expect(registry.schemasFor(AgentMode.fast), equals(AgentTools.schemas()));
    });

    test('every built-in name is API-legal and schemas are well formed', () {
      for (final provider in BuiltinTools.providers()) {
        expect(
          ToolProvider.namePattern.hasMatch(provider.name),
          isTrue,
          reason: '${provider.name} must be a legal function name',
        );
        expect(provider.description, isNotEmpty);
        expect(provider.parametersSchema['type'], equals('object'));
        expect(provider.parametersSchema['properties'], isA<Map>());
        expect(provider.parametersSchema['required'], isA<List>());
      }
    });

    test('schema list is memoized — repeated calls return the same list', () {
      final registry = ToolRegistry(onLog: (_) {})
        ..registerAll(BuiltinTools.providers());
      final first = registry.schemasFor(AgentMode.planning);
      final second = registry.schemasFor(AgentMode.planning);
      expect(identical(first, second), isTrue);

      registry.register(_CountingProvider('extra_tool'));
      final third = registry.schemasFor(AgentMode.planning);
      expect(identical(first, third), isFalse);
      expect(third.length, equals(first.length + 1));
    });
  });

  group('W1 · reversible cleanup', () {
    test('disposeAll runs every onUnload exactly once and empties', () async {
      final a = _CountingProvider('tool_a');
      final b = _CountingProvider('tool_b');
      final registry = ToolRegistry(onLog: (_) {})..registerAll([a, b]);

      await registry.disposeAll();

      expect(a.unloadCount, equals(1));
      expect(b.unloadCount, equals(1));
      expect(registry.isEmpty, isTrue);
      expect(registry.getTools(AgentMode.fast), isEmpty);
    });

    test('a throwing onUnload does not stop the rest', () async {
      final boom = _ThrowingProvider('tool_boom');
      final after = _CountingProvider('tool_after');
      final logs = <String>[];
      final registry = ToolRegistry(onLog: logs.add)
        ..registerAll([boom, after]);

      await registry.disposeAll();

      expect(boom.unloadCount, equals(1));
      expect(after.unloadCount, equals(1));
      expect(logs.any((l) => l.contains('onUnload failed')), isTrue);
    });

    test('unregister releases just that tool', () async {
      final a = _CountingProvider('tool_a');
      final b = _CountingProvider('tool_b');
      final registry = ToolRegistry(onLog: (_) {})..registerAll([a, b]);

      expect(await registry.unregister('tool_a'), isTrue);
      expect(await registry.unregister('tool_a'), isFalse);
      expect(a.unloadCount, equals(1));
      expect(b.unloadCount, equals(0));
      expect(registry.names, equals(['tool_b']));
    });

    test('reopen makes a disposed registry usable again', () async {
      final registry = ToolRegistry(onLog: (_) {})
        ..registerAll(BuiltinTools.providers());
      await registry.disposeAll();

      registry.register(_CountingProvider('ignored_after_dispose'));
      expect(registry.isEmpty, isTrue);

      registry
        ..reopen()
        ..registerAll(BuiltinTools.providers());
      expect(registry.length, equals(BuiltinTools.providers().length));
    });
  });

  group('W1 · registration hygiene', () {
    test('an illegal tool name is rejected and logged', () {
      final logs = <String>[];
      final registry = ToolRegistry(onLog: logs.add)
        ..register(_CountingProvider('mcp:server:tool'));

      expect(registry.isEmpty, isTrue);
      expect(logs.single, contains('rejected'));
    });

    test('re-registering a name replaces it and logs', () {
      final logs = <String>[];
      final registry = ToolRegistry(onLog: logs.add)
        ..register(_CountingProvider('dup_tool'))
        ..register(_CountingProvider('dup_tool'));

      expect(registry.length, equals(1));
      expect(logs.any((l) => l.contains('replacing existing')), isTrue);
    });

    test('a third-party provider is gated by its declared surface', () {
      final registry = ToolRegistry(onLog: (_) {})
        ..register(_CountingProvider('plugin_reader'))
        ..register(
          _CountingProvider('plugin_writer', surface: ToolSurface.mutating),
        );

      expect(
        registry.getTools(AgentMode.planning).map((p) => p.name),
        equals(['plugin_reader']),
      );
      expect(registry.getTools(AgentMode.fast).length, equals(2));
      expect(registry.getTools(AgentMode.ask), isEmpty);
    });

    test('allowedTools narrows the surface on top of the mode', () {
      final registry = ToolRegistry(onLog: (_) {})
        ..registerAll(BuiltinTools.providers());
      final narrowed = registry
          .getTools(
            AgentMode.fast,
            allowedTools: const {'read_file', 'search_files', 'web_fetch'},
          )
          .map((p) => p.name)
          .toSet();

      expect(narrowed, equals({'read_file', 'search_files', 'web_fetch'}));
      expect(
        registry.isAllowedInMode(
          AgentMode.fast,
          'write_file',
          allowedTools: const {'read_file'},
        ),
        isFalse,
      );
    });
  });

  group('W1 · AgentTools facade still executes through the registry', () {
    test('read_file keeps its line-numbered output', () async {
      final backend = _MemoryBackend()..files['notes.txt'] = 'alpha\nbeta';
      final tools = AgentTools(
        backend: backend,
        projectRelativeRoot: '',
        snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
      );

      final out = await tools.execute('read_file', {'path': 'notes.txt'});
      expect(out, equals('1: alpha\n2: beta\n'));
    });

    test('an unknown tool answers exactly as before', () async {
      final backend = _MemoryBackend();
      final tools = AgentTools(
        backend: backend,
        projectRelativeRoot: '',
        snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
      );

      expect(
        await tools.execute('nope', const {}),
        equals('Unknown tool: nope'),
      );
    });

    test('a shared registry is not disposed by the facade', () async {
      final backend = _MemoryBackend();
      final shared = ToolRegistry(onLog: (_) {})
        ..registerAll(BuiltinTools.providers());
      final tools = AgentTools(
        registry: shared,
        backend: backend,
        projectRelativeRoot: '',
        snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
      );

      expect(tools.ownsRegistry, isFalse);
      await tools.dispose();
      expect(shared.isEmpty, isFalse);
    });

    test('a private registry is disposed by the facade', () async {
      final backend = _MemoryBackend();
      final tools = AgentTools(
        backend: backend,
        projectRelativeRoot: '',
        snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
      );

      expect(tools.ownsRegistry, isTrue);
      await tools.dispose();
      expect(tools.registry.isEmpty, isTrue);
    });

    test('providers are context-free: one provider, two contexts', () async {
      final provider = BuiltinTools.providers().firstWhere(
        (p) => p.name == 'read_file',
      );
      final first = _MemoryBackend()..files['a.txt'] = 'one';
      final second = _MemoryBackend()..files['a.txt'] = 'two';

      expect(
        await provider.execute({'path': 'a.txt'}, _context(first)),
        equals('1: one\n'),
      );
      expect(
        await provider.execute({'path': 'a.txt'}, _context(second)),
        equals('1: two\n'),
      );
    });
  });
}
