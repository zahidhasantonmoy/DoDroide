import 'dart:async';
import 'package:http/http.dart' as http;
import 'router_v2_models.dart';

/// Tracks reachability of PC-hosted local servers (Ollama, LM Studio, llama.cpp,
/// Jan, LocalAI) and phone-local Termux server (`127.0.0.1:8080/v1`) (§8).
///
/// Health-checked every 60s; unreachable local providers are marked offline
/// with a log line and skipped automatically in favor of cloud fallbacks.
class ProviderHealthMonitor {
  ProviderHealthMonitor({
    http.Client? client,
    this.probeTimeout = const Duration(seconds: 3),
    this.onLog,
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration probeTimeout;
  final void Function(String line)? onLog;

  final Map<String, bool> _healthy = {};
  final Map<String, DateTime> _lastChecked = {};
  final Map<String, String?> _lastError = {};
  Timer? _timer;

  bool isHealthy(String providerId, {bool defaultValue = true}) =>
      _healthy[providerId] ?? defaultValue;

  DateTime? lastCheckedAt(String providerId) => _lastChecked[providerId];
  String? lastError(String providerId) => _lastError[providerId];

  void setHealthForTest(String providerId, bool healthy) {
    _healthy[providerId] = healthy;
    _lastChecked[providerId] = DateTime.now();
  }

  /// Probes `/models` on an OpenAI-compatible provider base URL.
  Future<bool> probeProvider(
    RouterProviderConfig provider, {
    String? apiKey,
  }) async {
    final normalized = provider.baseUrl.endsWith('/')
        ? provider.baseUrl.substring(0, provider.baseUrl.length - 1)
        : provider.baseUrl;
    final uri = Uri.parse('$normalized/models');
    try {
      final resp = await _client
          .get(
            uri,
            headers: {
              if (apiKey != null && apiKey.isNotEmpty)
                'Authorization': 'Bearer $apiKey',
            },
          )
          .timeout(probeTimeout);
      final ok = resp.statusCode >= 200 && resp.statusCode < 400;
      _record(
        provider,
        ok,
        ok ? null : 'HTTP ${resp.statusCode}',
      );
      return ok;
    } catch (e) {
      _record(provider, false, e.toString());
      return false;
    }
  }

  void _record(RouterProviderConfig provider, bool ok, String? error) {
    final prev = _healthy[provider.id];
    _healthy[provider.id] = ok;
    _lastChecked[provider.id] = DateTime.now();
    _lastError[provider.id] = error;
    if (prev != ok) {
      onLog?.call(
        ok
            ? 'health: provider=${provider.id} online'
            : 'health: provider=${provider.id} offline (${error ?? "unreachable"})',
      );
    }
  }

  /// Starts periodic 60s health probing for all local providers.
  void startPeriodicChecks(
    List<RouterProviderConfig> providers, {
    Duration interval = const Duration(seconds: 60),
  }) {
    stop();
    final localProviders = providers.where((p) => p.isLocal).toList();
    if (localProviders.isEmpty) return;

    Future<void> runCheck() async {
      for (final p in localProviders) {
        await probeProvider(p);
      }
    }

    unawaited(runCheck());
    _timer = Timer.periodic(interval, (_) => unawaited(runCheck()));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    stop();
    _client.close();
  }
}
