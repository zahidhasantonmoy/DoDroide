import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Prefix used inside JSON configs to reference secrets stored in Android Keystore.
const String kSecureStorePrefix = 'app-secure-store:';

abstract class SecureKeyStore {
  Future<void> writeSecret(String keyId, String value);
  Future<String?> readSecret(String keyId);
  Future<void> deleteSecret(String keyId);

  bool isReference(String? value) =>
      value != null &&
      value.startsWith(kSecureStorePrefix) &&
      value.length > kSecureStorePrefix.length;

  String extractKeyId(String ref) => ref.substring(kSecureStorePrefix.length);

  String makeReference(String keyId) => '$kSecureStorePrefix$keyId';

  Future<String?> resolveReferenceOrNull(String? value) async {
    if (value == null || value.isEmpty) return null;
    if (isReference(value)) {
      return readSecret(extractKeyId(value));
    }
    return null;
  }
}

/// Hardware-backed Android Keystore implementation using EncryptedSharedPreferences.
class PlatformSecureKeyStore extends SecureKeyStore {
  PlatformSecureKeyStore()
    : _storage = const FlutterSecureStorage(
        aOptions: AndroidOptions(encryptedSharedPreferences: true),
      );

  final FlutterSecureStorage _storage;

  @override
  Future<void> writeSecret(String keyId, String value) {
    return _storage.write(key: 'dodroide_$keyId', value: value);
  }

  @override
  Future<String?> readSecret(String keyId) {
    return _storage.read(key: 'dodroide_$keyId');
  }

  @override
  Future<void> deleteSecret(String keyId) {
    return _storage.delete(key: 'dodroide_$keyId');
  }
}

/// Fast in-memory key store for unit & widget tests.
class InMemorySecureKeyStore extends SecureKeyStore {
  final Map<String, String> _values = {};

  @override
  Future<void> writeSecret(String keyId, String value) async {
    _values[keyId] = value;
  }

  @override
  Future<String?> readSecret(String keyId) async => _values[keyId];

  @override
  Future<void> deleteSecret(String keyId) async {
    _values.remove(keyId);
  }
}

/// Controls Android WindowManager FLAG_SECURE to hide sensitive screens from screenshots/recents.
class FlagSecureController {
  const FlagSecureController([
    this._channel = const MethodChannel('com.dodroide.app/system'),
  ]);

  final MethodChannel _channel;

  Future<void> setEnabled(bool enabled) async {
    try {
      await _channel.invokeMethod<bool>('setFlagSecure', {'enabled': enabled});
    } catch (_) {
      // No-op on non-Android platforms or tests.
    }
  }
}

final secureKeyStoreProvider = Provider<SecureKeyStore>(
  (ref) => PlatformSecureKeyStore(),
);
final flagSecureControllerProvider = Provider<FlagSecureController>(
  (ref) => const FlagSecureController(),
);
