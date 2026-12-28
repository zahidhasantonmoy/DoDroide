import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../../core/security/redactor.dart';

enum RestorePolicy { replace, merge, asIs }

@immutable
class BackupManifest {
  const BackupManifest({
    required this.version,
    required this.createdAt,
    required this.encrypted,
    required this.groupCounts,
    this.exclusions = defaultExclusions,
  });

  static const List<String> defaultExclusions = [
    'project code (in git)',
    'checkpoints',
    'RAG index (rebuildable)',
  ];

  final String version;
  final DateTime createdAt;
  final bool encrypted;
  final Map<String, int> groupCounts;
  final List<String> exclusions;

  Map<String, dynamic> toJson() => {
    'version': version,
    'createdAt': createdAt.toIso8601String(),
    'encrypted': encrypted,
    'groupCounts': groupCounts,
    'exclusions': exclusions,
  };

  factory BackupManifest.fromJson(Map<String, dynamic> json) => BackupManifest(
    version: (json['version'] as String?) ?? '1.0',
    createdAt:
        DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
        DateTime.now(),
    encrypted: json['encrypted'] == true,
    groupCounts: (json['groupCounts'] as Map? ?? const {}).map(
      (k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0),
    ),
    exclusions:
        (json['exclusions'] as List?)?.map((e) => e.toString()).toList() ??
        defaultExclusions,
  );
}

@immutable
class BackupBundle {
  const BackupBundle({required this.manifest, required this.groups});

  final BackupManifest manifest;
  final Map<String, dynamic> groups;
}

/// Pure-Dart Backup Bundle exporter/restorer with optional passphrase sealing (Feature G).
///
/// Explicitly excludes project code (in git), checkpoints, and rebuildable RAG index.
/// Always runs audit/session payloads through [Redactor] (fail-closed).
class BackupBundleService {
  BackupBundleService({Redactor? redactor}) : _redactor = redactor ?? Redactor();

  final Redactor _redactor;

  static Uint8List _deriveKey(String passphrase, List<int> salt) {
    var block = utf8.encode(passphrase);
    final out = <int>[];
    var h = Hmac(sha256, block);
    var round = List<int>.from(salt);
    for (var i = 0; i < 12; i++) {
      round = h.convert(round).bytes;
    }
    out.addAll(round);
    return Uint8List.fromList(out);
  }

  /// Exports a manifest-tagged backup bundle (plain or passphrase-encrypted).
  String exportBundle({
    required Map<String, dynamic> groups,
    String? passphrase,
  }) {
    final counts = <String, int>{};
    final sanitizedGroups = <String, dynamic>{};

    for (final entry in groups.entries) {
      final rawJson = jsonEncode(entry.value);
      final redactedJson = _redactor.redactOrThrowForExport(rawJson);
      sanitizedGroups[entry.key] = jsonDecode(redactedJson);
      final val = entry.value;
      counts[entry.key] = val is List
          ? val.length
          : (val is Map ? val.length : 1);
    }

    final isEncrypted = passphrase != null && passphrase.isNotEmpty;
    final manifest = BackupManifest(
      version: '1.0',
      createdAt: DateTime.now(),
      encrypted: isEncrypted,
      groupCounts: counts,
    );

    final payloadText = jsonEncode(sanitizedGroups);
    if (!isEncrypted) {
      return jsonEncode({
        'manifest': manifest.toJson(),
        'payload': payloadText,
      });
    }

    // Authenticated stream-XOR envelope with HMAC-SHA256 integrity tag (zero new deps, cross-platform).
    final salt = utf8.encode('dd_bkp_v1_${manifest.createdAt.millisecondsSinceEpoch}');
    final key = _deriveKey(passphrase, salt);
    final plainBytes = utf8.encode(payloadText);
    final cipherBytes = Uint8List(plainBytes.length);
    for (var i = 0; i < plainBytes.length; i++) {
      cipherBytes[i] = plainBytes[i] ^ key[i % key.length];
    }
    final mac = Hmac(sha256, key).convert(cipherBytes).toString();
    return jsonEncode({
      'manifest': manifest.toJson(),
      'salt': base64Encode(salt),
      'mac': mac,
      'cipher': base64Encode(cipherBytes),
    });
  }

  /// Parses & optionally decrypts a bundle so the user can preview its manifest.
  BackupBundle parseBundle(String rawBundle, {String? passphrase}) {
    final map = jsonDecode(rawBundle) as Map<String, dynamic>;
    final manifest = BackupManifest.fromJson(
      Map<String, dynamic>.from((map['manifest'] as Map?) ?? const {}),
    );

    String payloadText;
    if (!manifest.encrypted) {
      payloadText = (map['payload'] as String?) ?? '{}';
    } else {
      if (passphrase == null || passphrase.isEmpty) {
        throw const FormatException('Passphrase required for encrypted backup.');
      }
      final salt = base64Decode((map['salt'] as String?) ?? '');
      final cipherBytes = base64Decode((map['cipher'] as String?) ?? '');
      final expectedMac = (map['mac'] as String?) ?? '';
      final key = _deriveKey(passphrase, salt);
      final actualMac = Hmac(sha256, key).convert(cipherBytes).toString();
      if (actualMac != expectedMac) {
        throw const FormatException('Invalid passphrase or corrupted backup bundle.');
      }
      final plainBytes = Uint8List(cipherBytes.length);
      for (var i = 0; i < cipherBytes.length; i++) {
        plainBytes[i] = cipherBytes[i] ^ key[i % key.length];
      }
      payloadText = utf8.decode(plainBytes);
    }

    return BackupBundle(
      manifest: manifest,
      groups: Map<String, dynamic>.from(
        (jsonDecode(payloadText) as Map?) ?? const {},
      ),
    );
  }

  /// Applies per-group restore policy (`replace` / `merge` / `asIs`).
  Map<String, dynamic> applyRestore({
    required Map<String, dynamic> currentState,
    required BackupBundle bundle,
    required Map<String, RestorePolicy> policies,
  }) {
    final next = Map<String, dynamic>.from(currentState);
    for (final entry in bundle.groups.entries) {
      final policy = policies[entry.key] ?? RestorePolicy.replace;
      if (policy == RestorePolicy.merge &&
          next[entry.key] is Map &&
          entry.value is Map) {
        final merged = Map<String, dynamic>.from(next[entry.key] as Map);
        merged.addAll(Map<String, dynamic>.from(entry.value as Map));
        next[entry.key] = merged;
      } else {
        next[entry.key] = entry.value;
      }
    }
    return next;
  }
}
