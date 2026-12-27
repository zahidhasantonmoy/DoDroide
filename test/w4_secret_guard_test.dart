import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:dodroide/core/security/secret_guard.dart';
import 'package:dodroide/engine/tools/agent_tools.dart';
import 'package:dodroide/engine/tools/snapshot_manager.dart';
import 'package:dodroide/features/config/config_models.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';

void main() {
  group('W4 · guard.blockedPaths', () {
    final guard = SecretGuard.fromConfig(
      (ConfigDefaults.appConfig()['guard'] as Map).cast<String, dynamic>(),
    );

    test('the shipped defaults are what the guard actually enforces', () {
      // Regression: these four keys used to exist only as config text that no
      // code read, so the config promised protection the engine never applied.
      expect(guard.blockedPaths, SecretGuard.defaultBlockedPaths);
      expect(guard.secretScan, isTrue);
      expect(guard.redactSecretsInChat, isTrue);
    });

    test('blocks .env at the root and nested', () {
      expect(guard.isPathBlocked('.env'), isTrue);
      expect(guard.isPathBlocked('backend/.env'), isTrue);
      expect(guard.isPathBlocked('a/b/c/.env'), isTrue);
    });

    test('blocks pem keys and id_rsa anywhere', () {
      expect(guard.isPathBlocked('key.pem'), isTrue);
      expect(guard.isPathBlocked('certs/server.pem'), isTrue);
      expect(guard.isPathBlocked('deep/nest/ca.pem'), isTrue);
      expect(guard.isPathBlocked('id_rsa'), isTrue);
      expect(guard.isPathBlocked('.ssh/id_rsa'), isTrue);
    });

    test('blocks anything under a secrets folder', () {
      expect(guard.isPathBlocked('secrets/prod.json'), isTrue);
      expect(guard.isPathBlocked('infra/secrets/db/password.txt'), isTrue);
    });

    test('leaves ordinary project files alone', () {
      for (final path in [
        'lib/main.dart',
        'README.md',
        'env.example',
        'environment.ts',
        'docs/pem-format-notes.md',
        'lib/id_rsa_helper.dart',
      ]) {
        expect(guard.isPathBlocked(path), isFalse, reason: path);
      }
    });

    test('normalises separators and leading ./ before matching', () {
      expect(guard.isPathBlocked('./.env'), isTrue);
      expect(guard.isPathBlocked(r'backend\.env'), isTrue);
      expect(guard.isPathBlocked('/secrets/x'), isTrue);
    });

    test('assertPathAllowed reports which pattern matched', () {
      expect(
        () => guard.assertPathAllowed('backend/.env'),
        throwsA(
          isA<BlockedPathException>()
              .having((e) => e.pattern, 'pattern', '.env')
              .having((e) => e.path, 'path', 'backend/.env'),
        ),
      );
      expect(() => guard.assertPathAllowed('lib/main.dart'), returnsNormally);
    });

    test('an empty blockedPaths list disables path blocking', () {
      final open = SecretGuard.fromConfig(const {'blockedPaths': <String>[]});
      expect(open.isPathBlocked('.env'), isFalse);
    });

    test('a missing guard section keeps the shipped defaults', () {
      // Deleting the key must not silently drop protection.
      final fallback = SecretGuard.fromConfig(null);
      expect(fallback.isPathBlocked('.env'), isTrue);
    });
  });

  group('W4 · secret scanning and redaction', () {
    final guard = SecretGuard.fromConfig(null);

    test('detects common provider key shapes', () {
      // Google keys are exactly `AIza` + 35 chars; the fixture has to match
      // that shape or the generic assigned-secret rule claims the span first.
      final googleKey = 'AIza${'B' * 35}';
      expect(googleKey.length, 39);
      final cases = <String, String>{
        'sk-abcdefghijklmnopqrstuvwxyz012345': 'OpenAI-style key',
        'ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123': 'GitHub token',
        'AKIAIOSFODNN7EXAMPLE': 'AWS access key id',
        googleKey: 'Google API key',
        'xoxb-123456789012-abcdefghijkl': 'Slack token',
      };
      cases.forEach((secret, label) {
        // Bare, with no `name =` around it: the named rule must stand alone.
        expect(guard.describe('found $secret here'), contains(label),
            reason: secret);
      });
    });

    test('redacts a key pasted in prose and keeps the prose', () {
      const text =
          'Here is my key sk-abcdefghijklmnopqrstuvwxyz012345 please use it';
      final out = guard.redact(text);
      expect(out, isNot(contains('sk-abcdefghijklmnopqrstuvwxyz012345')));
      expect(out, contains('Here is my key'));
      expect(out, contains('please use it'));
      expect(out, contains(SecretGuard.mask));
    });

    test('redacts every occurrence, not just the first', () {
      const text =
          'a sk-aaaaaaaaaaaaaaaaaaaaaaaa b sk-bbbbbbbbbbbbbbbbbbbbbbbb c';
      final out = guard.redact(text);
      expect(out, isNot(contains('sk-aaaa')));
      expect(out, isNot(contains('sk-bbbb')));
      expect(SecretGuard.mask.allMatches(out).length, 2);
      expect(out.startsWith('a '), isTrue);
      expect(out.endsWith(' c'), isTrue);
    });

    test('redacts a whole PEM private key block', () {
      const pem = '''
-----BEGIN RSA PRIVATE KEY-----
MIIEowIBAAKCAQEAx0tC3nQ1ZmRkZmRmZGZtZmRtZmRtZmRtZmRtZmRtZmRt
-----END RSA PRIVATE KEY-----''';
      final out = guard.redact('before\n$pem\nafter');
      expect(out, isNot(contains('MIIEow')));
      expect(out, contains('before'));
      expect(out, contains('after'));
    });

    test('redacts assigned secrets by variable name', () {
      final out = guard.redact('DB_PASSWORD="hunter2-correct-horse"');
      expect(out, isNot(contains('hunter2-correct-horse')));
      expect(out, contains('DB_PASSWORD'));
    });

    test('leaves ordinary code untouched', () {
      const code = 'final total = items.length * 2; // sk- prefix mentioned';
      expect(guard.redact(code), code);
      expect(guard.hasSecrets(code), isFalse);
    });

    test('findings never overlap, so redaction cannot double-mask', () {
      // A JWT also matches the bearer rule; the scan must pick one span.
      const jwt =
          'Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dBjftJeZ4CVPmB92K27uhbUJU1p1r';
      final findings = guard.scan(jwt);
      for (var i = 1; i < findings.length; i++) {
        expect(findings[i].start, greaterThanOrEqualTo(findings[i - 1].end));
      }
      expect(guard.redact(jwt), isNot(contains('dBjftJeZ4CVPmB92K27uhbUJU1p1r')));
    });

    test('redactSecretsInChat=false keeps text verbatim', () {
      final off = SecretGuard.fromConfig(const {
        'secretScan': true,
        'redactSecretsInChat': false,
      });
      const text = 'sk-abcdefghijklmnopqrstuvwxyz012345';
      expect(off.redact(text), text);
      // Scanning still reports, so UI notices keep working.
      expect(off.hasSecrets(text), isTrue);
    });

    test('secretScan=false turns scanning and redaction off together', () {
      final off = SecretGuard.fromConfig(const {'secretScan': false});
      const text = 'sk-abcdefghijklmnopqrstuvwxyz012345';
      expect(off.scan(text), isEmpty);
      expect(off.redact(text), text);
    });

    test('disabled() blocks and redacts nothing', () {
      final off = SecretGuard.disabled();
      expect(off.isPathBlocked('.env'), isFalse);
      expect(off.redact('sk-abcdefghijklmnopqrstuvwxyz012345'),
          'sk-abcdefghijklmnopqrstuvwxyz012345');
    });

    test('scanning a large file stays fast', () {
      final haystack = List.filled(4000, 'const x = 1; // ordinary line').join('\n');
      final sw = Stopwatch()..start();
      guard.redact(haystack);
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });
  });

  group('W4 · the file tools actually enforce the guard', () {
    late _MemoryBackend backend;
    late AgentTools tools;

    setUp(() {
      backend = _MemoryBackend()
        ..files['.env'] = 'OPENAI_KEY=sk-abcdefghijklmnopqrstuvwxyz012345'
        ..files['lib/main.dart'] = 'void main() {}';
      tools = AgentTools(
        backend: backend,
        projectRelativeRoot: '',
        snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
      );
    });

    tearDown(() async => tools.dispose());

    test('read_file refuses a blocked path instead of leaking it', () async {
      final out = await tools.execute('read_file', {'path': '.env'});
      expect(out, startsWith('Error:'));
      expect(out, contains('guard.blockedPaths'));
      expect(out, isNot(contains('sk-abcdefghijklmnopqrstuvwxyz012345')));
    });

    test('write_file refuses to create a blocked path', () async {
      final out = await tools.execute('write_file', {
        'path': 'infra/secrets/token.txt',
        'content': 'hunter2',
      });
      expect(out, startsWith('Error:'));
      expect(backend.files.containsKey('infra/secrets/token.txt'), isFalse);
    });

    test('edit_file refuses a blocked path and leaves it unchanged', () async {
      final before = backend.files['.env'];
      final out = await tools.execute('edit_file', {
        'path': '.env',
        'target': 'OPENAI_KEY',
        'replacement': 'LEAKED',
      });
      expect(out, startsWith('Error:'));
      expect(backend.files['.env'], before);
    });

    test('the refusal names the pattern so the model can explain it', () async {
      final out = await tools.execute('read_file', {'path': 'server.pem'});
      expect(out, contains('**/*.pem'));
    });

    test('ordinary files still read normally', () async {
      final out = await tools.execute('read_file', {'path': 'lib/main.dart'});
      expect(out, isNot(startsWith('Error:')));
      expect(out, contains('void main()'));
    });

    test('a guard-free context can still reach everything', () async {
      final open = AgentTools(
        backend: backend,
        projectRelativeRoot: '',
        snapshots: SnapshotManager(backend, projectRelativeRoot: ''),
        guard: SecretGuard.disabled(),
      );
      addTearDown(open.dispose);
      final out = await open.execute('read_file', {'path': '.env'});
      expect(out, isNot(startsWith('Error:')));
    });
  });
}

/// In-memory backend so the end-to-end guard checks need no device.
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
