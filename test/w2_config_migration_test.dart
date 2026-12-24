import 'dart:convert';
import 'dart:typed_data';

import 'package:dodroide/features/config/config_models.dart';
import 'package:dodroide/features/config/config_repository.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:flutter_test/flutter_test.dart';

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
    return Uint8List.fromList(utf8.encode(text));
  }

  @override
  Future<void> writeBytes(String relativePath, Uint8List bytes) async {
    files[relativePath] = utf8.decode(bytes);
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

Map<String, dynamic> _read(_MemoryBackend backend, ConfigFileKind kind) =>
    jsonDecode(backend.files[kind.resolvePath()]!) as Map<String, dynamic>;

void main() {
  late _MemoryBackend backend;
  const repo = ConfigRepository();

  setUp(() => backend = _MemoryBackend());

  group('W2 · config defaults migration', () {
    test('a v1 mcp.json gains the built-in test server', () async {
      // Exactly what an install from before W2 holds on disk.
      backend.files[ConfigFileKind.mcp.resolvePath()] =
          '{"configVersion": 1, "servers": []}';

      final migrated = await repo.migrateDefaults(backend);

      expect(migrated, contains(ConfigFileKind.mcp));
      final mcp = _read(backend, ConfigFileKind.mcp);
      expect(mcp['configVersion'], 2);
      final servers = (mcp['servers'] as List).cast<Map>();
      expect(servers, hasLength(1));
      expect(servers.single['name'], 'dodroide-test');
      expect(
        servers.single['enabled'],
        isFalse,
        reason: 'the seeded server must stay opt-in',
      );
    });

    test('a v1 permissions.json gains the mcp section', () async {
      backend.files[ConfigFileKind.permissions.resolvePath()] = jsonEncode({
        'configVersion': 1,
        'preset': 'askRisky',
        'tools': {'read_file': 'allow'},
      });

      await repo.migrateDefaults(backend);

      final perms = _read(backend, ConfigFileKind.permissions);
      expect(perms['configVersion'], 2);
      expect(perms['mcp'], isA<Map>());
      expect((perms['mcp'] as Map)['default'], 'ask');
    });

    test('a user\'s own values are never overwritten', () async {
      backend.files[ConfigFileKind.permissions.resolvePath()] = jsonEncode({
        'configVersion': 1,
        'preset': 'yolo',
        'tools': {'read_file': 'deny', 'run_command': 'allow'},
        'allowedCommands': ['only-mine'],
      });

      await repo.migrateDefaults(backend);

      final perms = _read(backend, ConfigFileKind.permissions);
      expect(perms['preset'], 'yolo');
      expect((perms['tools'] as Map)['read_file'], 'deny');
      expect((perms['tools'] as Map)['run_command'], 'allow');
      expect(perms['allowedCommands'], ['only-mine']);
      // Keys the user never had are still filled in.
      expect((perms['tools'] as Map)['write_file'], 'ask');
    });

    test('an edited built-in server entry keeps the edit', () async {
      backend.files[ConfigFileKind.mcp.resolvePath()] = jsonEncode({
        'configVersion': 1,
        'servers': [
          {
            'name': 'dodroide-test',
            'transport': 'http',
            'url': 'http://127.0.0.1:9999/mcp',
            'enabled': true,
          },
        ],
      });

      await repo.migrateDefaults(backend);

      final servers = (_read(backend, ConfigFileKind.mcp)['servers'] as List)
          .cast<Map>();
      expect(servers, hasLength(1), reason: 'no duplicate entry is appended');
      expect(servers.single['url'], 'http://127.0.0.1:9999/mcp');
      expect(servers.single['enabled'], isTrue);
    });

    test('a user-added server survives alongside the seeded one', () async {
      backend.files[ConfigFileKind.mcp.resolvePath()] = jsonEncode({
        'configVersion': 1,
        'servers': [
          {
            'name': 'my-server',
            'transport': 'stdio',
            'command': 'node',
            'args': ['server.js'],
          },
        ],
      });

      await repo.migrateDefaults(backend);

      final names = (_read(backend, ConfigFileKind.mcp)['servers'] as List)
          .cast<Map>()
          .map((s) => s['name'])
          .toList();
      expect(names, containsAll(['my-server', 'dodroide-test']));
    });

    test('an already-current file is left untouched', () async {
      final current = '${ConfigFileKind.mcp.defaultJson()}\n';
      backend.files[ConfigFileKind.mcp.resolvePath()] = current;

      final migrated = await repo.migrateDefaults(backend);

      expect(migrated, isNot(contains(ConfigFileKind.mcp)));
      expect(backend.files[ConfigFileKind.mcp.resolvePath()], current);
    });

    test('a malformed file is left for the validator to report', () async {
      const broken = '{ this is not json';
      backend.files[ConfigFileKind.mcp.resolvePath()] = broken;

      final migrated = await repo.migrateDefaults(backend);

      expect(migrated, isEmpty);
      expect(
        backend.files[ConfigFileKind.mcp.resolvePath()],
        broken,
        reason: 'rewriting it would destroy what the user was editing',
      );
    });

    test('a missing file is seeded, not migrated', () async {
      await repo.seedDefaultsIfMissing(backend);

      final servers =
          (_read(backend, ConfigFileKind.mcp)['servers'] as List).cast<Map>();
      expect(servers.single['name'], 'dodroide-test');
      expect(await repo.migrateDefaults(backend), isEmpty);
    });
  });
}
