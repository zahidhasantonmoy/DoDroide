import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dodroide/core/security/redactor.dart';
import 'package:dodroide/core/security/secure_key_store.dart';
import 'package:dodroide/core/security/vault_migration_service.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/pc_mode/live_mirror_bus.dart';
import 'package:dodroide/features/settings/vault_redaction_screen.dart';

class _FailingKeyStore extends SecureKeyStore {
  @override
  Future<void> deleteSecret(String keyId) async => throw StateError('Keystore locked');
  @override
  Future<String?> readSecret(String keyId) async => throw StateError('Keystore locked');
  @override
  Future<void> writeSecret(String keyId, String value) async => throw StateError('Keystore locked');
}

void main() {
  test('Redactor masks all 10 normative secret patterns and fails closed on export', () {
    final redactor = Redactor();
    final sample = [
      'ghp_1234567890abcdef12345',
      'github_pat_1234567890abcdef12345678',
      'sk-1234567890abcdef12345',
      'sk-ant-1234567890abcdef12345',
      'AKIAIOSFODNN7EXAMPLE',
      'xoxb-1234567890-abcdef',
      'Authorization: Bearer abcdef1234567890',
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U',
      'password=supersecretpass',
      '-----BEGIN PRIVATE KEY-----\nMIIE\n-----END PRIVATE KEY-----',
    ].join('\n');

    final res = redactor.redactDetailed(sample);
    expect(res.hitCount, greaterThanOrEqualTo(10));
    expect(res.text, isNot(contains('ghp_1234567890')));
    expect(res.text, isNot(contains('AKIAIOSFODNN7EXAMPLE')));
    expect(res.text, isNot(contains('supersecretpass')));
    expect(res.text, contains('██[REDACTED:github_token]██'));
    expect(res.text, contains('██[REDACTED:aws_key]██'));
    expect(res.text, contains('██[REDACTED:password]██'));

    // Fail-closed export check
    redactor.forceErrorForTesting = true;
    expect(
      () => redactor.redactOrThrowForExport('token=ghp_1234567890abcdef12345'),
      throwsA(isA<RedactionExportAbortedException>()),
    );
  });

  test('VaultMigrationService moves plaintext secrets to Keystore and wipes JSON', () async {
    final tmp = await Directory.systemTemp.createTemp('dd_p2_vault_');
    try {
      final cfg = File('${tmp.path}/config.json');
      await cfg.writeAsString(jsonEncode({
        'githubToken': 'ghp_SUPERSECRET12345678',
        'nested': {'apiKey': 'sk-OPENAISECRET12345678'},
      }));

      final ks = InMemorySecureKeyStore();
      final svc = VaultMigrationService(secureKeyStore: ks);
      final res = await svc.migrateConfigFile(cfg);

      expect(res.secured, isTrue);
      expect(res.migratedKeysCount, 2);
      final after = await cfg.readAsString();
      expect(after, isNot(contains('ghp_SUPERSECRET')));
      expect(after, isNot(contains('sk-OPENAISECRET')));
      expect(after, contains(kSecureStorePrefix));
    } finally {
      await tmp.delete(recursive: true);
    }
  });

  test('VaultMigrationService fails closed when Keystore is unavailable', () async {
    final tmp = await Directory.systemTemp.createTemp('dd_p2_fail_');
    try {
      final cfg = File('${tmp.path}/config.json');
      await cfg.writeAsString(jsonEncode({'apiKey': 'sk-test1234567890123'}));
      final svc = VaultMigrationService(secureKeyStore: _FailingKeyStore());
      final res = await svc.migrateConfigFile(cfg);
      expect(res.secured, isFalse);
      expect(res.blocksProtectedRuns, isTrue);
    } finally {
      await tmp.delete(recursive: true);
    }
  });

  test('LiveMirrorBus redacts secrets before emitting events', () {
    final bus = LiveMirrorBus();
    final ev = bus.emit(
      channel: 'logs',
      type: 'line',
      payload: {'summary': 'leaked ghp_1234567890abcdef12345'},
    );
    expect(ev.payload['summary'], isNot(contains('ghp_1234567890')));
    expect(ev.payload['summary'], contains('[REDACTED'));
  });

  testWidgets('VaultRedactionScreen playground masks pasted key', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: CadenceTheme.dark(),
          home: const Scaffold(
            body: VaultRedactionScreen(routerKeyCount: 20, hasGithubToken: true, hasGeminiKey: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Vault: secured ✓ · Android Keystore'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Test redaction'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('██[REDACTED:github_token]██'), findsOneWidget);
  });
}
