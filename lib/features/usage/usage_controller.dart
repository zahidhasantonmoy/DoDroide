import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../storage/storage_backend.dart';
import '../storage/storage_repository.dart';
import 'usage_models.dart';

/// Loads, records and saves the app-level token usage log.
///
/// App-level rather than per-project: a key's spend is a property of the key,
/// not of whichever project happened to be open.
class UsageController extends AsyncNotifier<UsageLog> {
  static const String logPath = 'app/usage.json';

  bool _disposed = false;

  /// Serialises writes so two model responses landing together cannot each
  /// read-modify-write the same day and lose one of the updates.
  Future<void> _writeChain = Future.value();

  @override
  Future<UsageLog> build() async {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    return _load();
  }

  Future<StorageBackend> _backend() async {
    final storage = await ref.read(storageControllerProvider.future);
    return ref.read(storageRepositoryProvider).activeBackendFor(storage);
  }

  Future<UsageLog> _load() async {
    try {
      final backend = await _backend();
      if (!await backend.exists(logPath)) return const UsageLog();
      final raw = await backend.readText(logPath);
      return UsageLog.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      // Usage data is informational; a corrupt log must never block the app.
      return const UsageLog();
    }
  }

  Future<void> _persist(UsageLog log) async {
    try {
      final backend = await _backend();
      await backend.ensureDirectory('app');
      await backend.writeText(
        logPath,
        const JsonEncoder.withIndent('  ').convert(log.toJson()),
      );
    } catch (_) {}
  }

  /// Adds one model response to today's totals.
  ///
  /// Called from the agent loop for every completion. A response that reports
  /// no tokens (a provider that omits `usage`) is ignored rather than logged as
  /// a zero, so call counts stay meaningful.
  Future<void> record({
    required String provider,
    required String model,
    String tier = 'cheap',
    required int promptTokens,
    required int completionTokens,
    DateTime? at,
  }) {
    if (_disposed) return Future.value();
    if (promptTokens <= 0 && completionTokens <= 0) return Future.value();
    _writeChain = _writeChain.then((_) async {
      if (_disposed) return;
      final current = state.valueOrNull ?? await _load();
      final updated = current.record(
        provider: provider.isEmpty ? 'unknown' : provider,
        model: model.isEmpty ? 'unknown' : model,
        tier: tier,
        promptTokens: promptTokens < 0 ? 0 : promptTokens,
        completionTokens: completionTokens < 0 ? 0 : completionTokens,
        at: at,
      );
      if (_disposed) return;
      state = AsyncData(updated);
      await _persist(updated);
    });
    return _writeChain;
  }

  /// Wipes the log — Settings → Usage → Reset.
  Future<void> reset() async {
    const empty = UsageLog();
    state = const AsyncData(empty);
    await _persist(empty);
  }

  Future<void> reload() async {
    state = const AsyncLoading();
    state = AsyncData(await _load());
  }
}

final usageControllerProvider =
    AsyncNotifierProvider<UsageController, UsageLog>(UsageController.new);
