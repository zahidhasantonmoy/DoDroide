import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'agent_mode.dart';
import 'key_pool_store.dart';
import 'llm_router.dart';

/// Cached probe result for one configured API endpoint (strictly zero secrets).
@immutable
class ApiProbeResult {
  const ApiProbeResult({
    required this.providerName,
    required this.platform,
    required this.model,
    required this.tier,
    required this.healthy,
    required this.latencyMs,
    this.statusCode,
    this.error,
    required this.checkedAt,
  });

  final String providerName;
  final String platform;
  final String model;
  final int tier;
  final bool healthy;
  final int latencyMs;
  final int? statusCode;
  final String? error;
  final DateTime checkedAt;

  Map<String, dynamic> toMaskedJson() => {
    'provider': providerName,
    'platform': platform,
    'model': model,
    'tier': tier,
    'healthy': healthy,
    'latencyMs': latencyMs,
    if (statusCode != null) 'statusCode': statusCode,
    if (error != null) 'error': error,
    'checkedAt': checkedAt.toIso8601String(),
  };
}

@immutable
class ApiWarmupState {
  const ApiWarmupState({
    this.isRunning = false,
    this.completedOnce = false,
    this.results = const {},
    this.lastCheckedAt,
  });

  final bool isRunning;
  final bool completedOnce;
  final Map<String, ApiProbeResult> results;
  final DateTime? lastCheckedAt;

  int get totalCount => results.length;
  int get healthyCount => results.values.where((r) => r.healthy).length;

  int? get fastestLatencyMs {
    final ok = results.values.where((r) => r.healthy && r.latencyMs >= 0);
    if (ok.isEmpty) return null;
    return ok.map((r) => r.latencyMs).reduce((a, b) => a < b ? a : b);
  }

  ApiWarmupState copyWith({
    bool? isRunning,
    bool? completedOnce,
    Map<String, ApiProbeResult>? results,
    DateTime? lastCheckedAt,
  }) => ApiWarmupState(
    isRunning: isRunning ?? this.isRunning,
    completedOnce: completedOnce ?? this.completedOnce,
    results: results ?? this.results,
    lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
  );

  Map<String, dynamic> toMaskedJson() => {
    'isRunning': isRunning,
    'completedOnce': completedOnce,
    'healthyCount': healthyCount,
    'totalCount': totalCount,
    if (fastestLatencyMs != null) 'fastestLatencyMs': fastestLatencyMs,
    if (lastCheckedAt != null)
      'lastCheckedAt': lastCheckedAt!.toIso8601String(),
    'results': [
      for (final r in results.values) r.toMaskedJson(),
    ],
  };
}

typedef EndpointProbeFn = Future<ApiProbeResult> Function(
  ProviderEndpoint endpoint,
);

/// Startup API health pre-check & priority routing service.
///
/// Runs **one** parallel health check across all configured API endpoints at
/// app startup (cached in memory), then reorders endpoints per [AgentMode]
/// so chats never waste time re-probing dead/slow keys from scratch on turn 1.
class ApiWarmupController extends Notifier<ApiWarmupState> {
  ApiWarmupController({
    EndpointProbeFn? probeOverride,
    this.maxConcurrency = 6,
    this.probeTimeout = const Duration(seconds: 4),
    this.onStatusChanged,
  }) : _probeOverride = probeOverride;

  final EndpointProbeFn? _probeOverride;
  final int maxConcurrency;
  final Duration probeTimeout;
  final void Function(ApiWarmupState state)? onStatusChanged;

  http.Client? _httpClient;

  @override
  ApiWarmupState build() {
    ref.onDispose(() {
      _httpClient?.close();
      _httpClient = null;
    });
    return const ApiWarmupState();
  }

  /// Runs startup warmup once if it hasn't completed yet.
  Future<void> warmupIfNeeded() async {
    if (state.isRunning || state.completedOnce) return;
    await recheckAll();
  }

  /// Probes all enabled LLM endpoints in parallel (capped at [maxConcurrency]).
  Future<ApiWarmupState> recheckAll({
    List<ProviderEndpoint>? overrideEndpoints,
  }) async {
    if (state.isRunning) return state;
    state = state.copyWith(isRunning: true);
    onStatusChanged?.call(state);

    try {
      final endpoints =
          overrideEndpoints ??
          await ref.read(keyPoolControllerProvider.notifier).buildActiveLlmEndpoints();
      final resultsMap = <String, ApiProbeResult>{};

      for (var i = 0; i < endpoints.length; i += maxConcurrency) {
        final batch = endpoints.skip(i).take(maxConcurrency).toList();
        final batchResults = await Future.wait(batch.map(_probeOne));
        for (final r in batchResults) {
          resultsMap[r.providerName] = r;
        }
      }

      state = ApiWarmupState(
        isRunning: false,
        completedOnce: true,
        results: resultsMap,
        lastCheckedAt: DateTime.now(),
      );
      onStatusChanged?.call(state);
      return state;
    } catch (_) {
      state = state.copyWith(
        isRunning: false,
        completedOnce: true,
        lastCheckedAt: DateTime.now(),
      );
      onStatusChanged?.call(state);
      return state;
    }
  }

  /// Immediately demotes an endpoint after a runtime `429`/`401`/`5xx`/timeout.
  void markUnhealthy(String providerName, {String? reason, int? statusCode}) {
    final existing = state.results[providerName];
    if (existing == null) return;
    final next = Map<String, ApiProbeResult>.from(state.results);
    next[providerName] = ApiProbeResult(
      providerName: existing.providerName,
      platform: existing.platform,
      model: existing.model,
      tier: existing.tier,
      healthy: false,
      latencyMs: existing.latencyMs,
      statusCode: statusCode ?? existing.statusCode,
      error: reason ?? existing.error,
      checkedAt: DateTime.now(),
    );
    state = state.copyWith(results: next);
    onStatusChanged?.call(state);
  }

  /// Reorders [raw] endpoints using cached startup warmup results:
  /// 1. Verified-healthy endpoints first (unprobed middle, known-dead last)
  /// 2. Mode priority: `Plan`/`Goal` prefer strongest tier (`1`); `Ask`/`Build`
  ///    balance tier + fastest verified latency.
  List<ProviderEndpoint> rankForMode(
    List<ProviderEndpoint> raw,
    AgentMode mode,
  ) {
    if (raw.length < 2 || state.results.isEmpty) return raw;
    final preferStrong = mode == AgentMode.planning || mode == AgentMode.goal;
    final copy = List<ProviderEndpoint>.from(raw);

    int healthRank(ProviderEndpoint e) {
      final p = state.results[e.name];
      if (p == null) return 1; // unprobed: middle
      return p.healthy ? 0 : 2; // healthy first, dead last
    }

    int latencyOf(ProviderEndpoint e) {
      final p = state.results[e.name];
      return p != null ? p.latencyMs : 99999;
    }

    copy.sort((a, b) {
      final ha = healthRank(a);
      final hb = healthRank(b);
      if (ha != hb) return ha.compareTo(hb);
      if (preferStrong) {
        final tCmp = a.tier.compareTo(b.tier);
        if (tCmp != 0) return tCmp;
        return latencyOf(a).compareTo(latencyOf(b));
      } else {
        final lCmp = latencyOf(a).compareTo(latencyOf(b));
        if (lCmp != 0) return lCmp;
        return a.tier.compareTo(b.tier);
      }
    });
    return copy;
  }

  Future<ApiProbeResult> _probeOne(ProviderEndpoint ep) async {
    if (_probeOverride != null) return _probeOverride(ep);
    final sw = Stopwatch()..start();
    final client = _httpClient ??= http.Client();
    final base = ep.baseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse('$base/models');
    if (uri == null) {
      return ApiProbeResult(
        providerName: ep.name,
        platform: ep.name,
        model: ep.model,
        tier: ep.tier,
        healthy: false,
        latencyMs: 0,
        error: 'Invalid URL',
        checkedAt: DateTime.now(),
      );
    }

    try {
      final headers = <String, String>{
        if (ep.apiKey != null && ep.apiKey!.isNotEmpty)
          'Authorization': 'Bearer ${ep.apiKey}',
      };
      final res = await client.get(uri, headers: headers).timeout(probeTimeout);
      sw.stop();
      // 200-299 = healthy; 404/405 still proves endpoint reachable (some OpenAI proxies omit /models).
      final ok = (res.statusCode >= 200 && res.statusCode < 300) ||
          res.statusCode == 404 ||
          res.statusCode == 405;
      return ApiProbeResult(
        providerName: ep.name,
        platform: ep.name,
        model: ep.model,
        tier: ep.tier,
        healthy: ok,
        latencyMs: sw.elapsedMilliseconds,
        statusCode: res.statusCode,
        error: ok ? null : 'HTTP ${res.statusCode}',
        checkedAt: DateTime.now(),
      );
    } catch (e) {
      sw.stop();
      return ApiProbeResult(
        providerName: ep.name,
        platform: ep.name,
        model: ep.model,
        tier: ep.tier,
        healthy: false,
        latencyMs: sw.elapsedMilliseconds,
        error: e.runtimeType.toString(),
        checkedAt: DateTime.now(),
      );
    }
  }
}

final apiWarmupControllerProvider =
    NotifierProvider<ApiWarmupController, ApiWarmupState>(
      ApiWarmupController.new,
    );
