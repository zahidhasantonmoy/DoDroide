import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import '../../core/security/secure_key_store.dart';

@immutable
class AppLockState {
  const AppLockState({
    this.enabled = false,
    this.hasPin = false,
    this.isLocked = false,
    this.biometricEnabled = false,
    this.failedAttempts = 0,
    this.lockoutUntil,
  });

  final bool enabled;
  final bool hasPin;
  final bool isLocked;
  final bool biometricEnabled;
  final int failedAttempts;
  final DateTime? lockoutUntil;

  bool isLockedOutAt(DateTime now) =>
      lockoutUntil != null && now.isBefore(lockoutUntil!);

  int remainingLockoutSeconds(DateTime now) {
    if (!isLockedOutAt(now)) return 0;
    return (lockoutUntil!.difference(now).inMilliseconds / 1000).ceil();
  }

  AppLockState copyWith({
    bool? enabled,
    bool? hasPin,
    bool? isLocked,
    bool? biometricEnabled,
    int? failedAttempts,
    DateTime? lockoutUntil,
    bool clearLockout = false,
  }) {
    return AppLockState(
      enabled: enabled ?? this.enabled,
      hasPin: hasPin ?? this.hasPin,
      isLocked: isLocked ?? this.isLocked,
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
      failedAttempts: failedAttempts ?? this.failedAttempts,
      lockoutUntil: clearLockout ? null : (lockoutUntil ?? this.lockoutUntil),
    );
  }
}

/// Manages salted SHA-256 PIN hashing in Android Hardware Keystore,
/// 5-attempt brute-force lockout, and BiometricPrompt authentication.
class AppLockController extends Notifier<AppLockState> {
  static const String _kHashKey = 'app_lock_pin_hash';
  static const String _kSaltKey = 'app_lock_pin_salt';
  static const String _kEnabledKey = 'app_lock_enabled';
  static const String _kBioKey = 'app_lock_biometric';
  static const int maxFailedAttempts = 5;
  static const Duration lockoutDuration = Duration(seconds: 30);

  final LocalAuthentication _localAuth = LocalAuthentication();

  @override
  AppLockState build() {
    Future.microtask(loadFromStore);
    return const AppLockState();
  }

  static String generateSalt([Random? random]) {
    final rng = random ?? Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes);
  }

  static String hashPin(String pin, String salt) {
    final digest = sha256.convert(utf8.encode('$salt::$pin'));
    return digest.toString();
  }

  Future<void> loadFromStore() async {
    final store = ref.read(secureKeyStoreProvider);
    final hash = await store.readSecret(_kHashKey);
    final enabledRaw = await store.readSecret(_kEnabledKey);
    final bioRaw = await store.readSecret(_kBioKey);
    final hasPin = hash != null && hash.isNotEmpty;
    final enabled = enabledRaw == 'true' && hasPin;
    state = state.copyWith(
      hasPin: hasPin,
      enabled: enabled,
      biometricEnabled: bioRaw == 'true',
      isLocked: enabled,
    );
  }

  Future<void> setPin(String pin) async {
    if (pin.length < 4) {
      throw ArgumentError('PIN must be at least 4 digits.');
    }
    final salt = generateSalt();
    final hash = hashPin(pin, salt);
    final store = ref.read(secureKeyStoreProvider);
    await store.writeSecret(_kSaltKey, salt);
    await store.writeSecret(_kHashKey, hash);
    await store.writeSecret(_kEnabledKey, 'true');
    state = state.copyWith(
      hasPin: true,
      enabled: true,
      failedAttempts: 0,
      clearLockout: true,
    );
  }

  Future<void> setEnabled(bool enabled) async {
    final store = ref.read(secureKeyStoreProvider);
    await store.writeSecret(_kEnabledKey, enabled ? 'true' : 'false');
    state = state.copyWith(
      enabled: enabled && state.hasPin,
      isLocked: enabled && state.hasPin ? state.isLocked : false,
    );
  }

  Future<void> setBiometricEnabled(bool enabled) async {
    final store = ref.read(secureKeyStoreProvider);
    await store.writeSecret(_kBioKey, enabled ? 'true' : 'false');
    state = state.copyWith(biometricEnabled: enabled);
  }

  Future<bool> verifyPin(String pin, {DateTime? nowOverride}) async {
    final now = nowOverride ?? DateTime.now();
    if (state.isLockedOutAt(now)) {
      return false;
    }

    final store = ref.read(secureKeyStoreProvider);
    final salt = await store.readSecret(_kSaltKey);
    final expected = await store.readSecret(_kHashKey);
    if (salt == null || expected == null) {
      return false;
    }

    final actual = hashPin(pin, salt);
    if (_constantTimeEquals(actual, expected)) {
      state = state.copyWith(
        isLocked: false,
        failedAttempts: 0,
        clearLockout: true,
      );
      return true;
    }

    final nextAttempts = state.failedAttempts + 1;
    if (nextAttempts >= maxFailedAttempts) {
      state = state.copyWith(
        failedAttempts: nextAttempts,
        lockoutUntil: now.add(lockoutDuration),
      );
    } else {
      state = state.copyWith(failedAttempts: nextAttempts);
    }
    return false;
  }

  Future<bool> authenticateBiometric() async {
    if (state.isLockedOutAt(DateTime.now())) return false;
    try {
      final supported = await _localAuth.isDeviceSupported();
      final canCheck = await _localAuth.canCheckBiometrics;
      if (!supported || !canCheck) return false;
      final ok = await _localAuth.authenticate(
        localizedReason: 'Unlock DoDroide workspace',
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );
      if (ok) {
        state = state.copyWith(
          isLocked: false,
          failedAttempts: 0,
          clearLockout: true,
        );
      }
      return ok;
    } catch (_) {
      return false;
    }
  }

  void lock() {
    if (state.enabled && state.hasPin) {
      state = state.copyWith(isLocked: true);
    }
  }

  void unlock() {
    state = state.copyWith(
      isLocked: false,
      failedAttempts: 0,
      clearLockout: true,
    );
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}

final appLockControllerProvider =
    NotifierProvider<AppLockController, AppLockState>(AppLockController.new);
