import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'secure_key_store.dart';

@immutable
class VaultMigrationResult {
  const VaultMigrationResult({
    required this.secured,
    required this.migratedKeysCount,
    this.errorMessage,
  });

  final bool secured;
  final int migratedKeysCount;
  final String? errorMessage;

  bool get blocksProtectedRuns => !secured;
}

/// One-time migration moving plaintext credentials into Android Keystore Vault (Feature C).
///
/// Never falls back to plaintext: if Keystore fails, returns `secured: false`
/// so callers block GitHub/agent runs with an explanatory banner.
class VaultMigrationService {
  VaultMigrationService({required this.secureKeyStore});

  final SecureKeyStore secureKeyStore;

  static const Set<String> _secretJsonKeys = {
    'apiKey',
    'api_key',
    'githubToken',
    'github_token',
    'geminiKey',
    'gemini_key',
    'vpnSecret',
    'vpn_secret',
    'token',
  };

  /// Migrates any plaintext credentials inside [configFile] into [secureKeyStore],
  /// replacing them with `app-secure-store:<id>` references and wiping plaintext.
  Future<VaultMigrationResult> migrateConfigFile(File configFile) async {
    try {
      // Probe Keystore health before touching plaintext.
      await secureKeyStore.writeSecret('__vault_probe__', 'ok');
      final probe = await secureKeyStore.readSecret('__vault_probe__');
      await secureKeyStore.deleteSecret('__vault_probe__');
      if (probe != 'ok') {
        return const VaultMigrationResult(
          secured: false,
          migratedKeysCount: 0,
          errorMessage: 'Android Keystore verification failed — refusing plaintext fallback.',
        );
      }

      if (!await configFile.exists()) {
        return const VaultMigrationResult(secured: true, migratedKeysCount: 0);
      }

      final raw = await configFile.readAsString();
      final decoded = jsonDecode(raw);
      var migrated = 0;

      Future<dynamic> walk(dynamic node, String prefix) async {
        if (node is Map) {
          final out = <String, dynamic>{};
          for (final entry in node.entries) {
            final k = entry.key.toString();
            final v = entry.value;
            if (_secretJsonKeys.contains(k) &&
                v is String &&
                v.isNotEmpty &&
                !secureKeyStore.isReference(v)) {
              final refId = '${prefix}_$k'.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_');
              await secureKeyStore.writeSecret(refId, v);
              out[k] = secureKeyStore.makeReference(refId);
              migrated++;
            } else {
              out[k] = await walk(v, '${prefix}_$k');
            }
          }
          return out;
        }
        if (node is List) {
          final out = <dynamic>[];
          for (var i = 0; i < node.length; i++) {
            out.add(await walk(node[i], '${prefix}_$i'));
          }
          return out;
        }
        return node;
      }

      final scrubbed = await walk(decoded, 'vault');
      if (migrated > 0) {
        final tmp = File('${configFile.path}.tmp');
        await tmp.writeAsString(
          const JsonEncoder.withIndent('  ').convert(scrubbed),
          flush: true,
        );
        await tmp.rename(configFile.path);
      }

      return VaultMigrationResult(secured: true, migratedKeysCount: migrated);
    } catch (e) {
      return VaultMigrationResult(
        secured: false,
        migratedKeysCount: 0,
        errorMessage: 'Vault unavailable ($e). GitHub and agent runs are blocked.',
      );
    }
  }
}
