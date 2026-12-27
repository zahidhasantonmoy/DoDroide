import 'dart:async';
import '../llm_router.dart';

/// Normative AI role names for Goal Mode (§4).
enum GoalAiRole { worker, supervisor, verifier }

/// Role-bound round-robin model/key router spanning the 20-key FreeLLM API pool (§14).
///
/// - Guarantees distinct first-choice providers across roles when multiple
///   providers are available.
/// - Assigns distinct current keys to `W1`, `W2`, `W3` to avoid intra-pool
///   429 collisions.
/// - Tracks per-role cooldowns so one paused role never blocks other roles.
/// - Exposes [smallestContextLimit] so Curator respects the smallest model cap.
class RoleModelRouter {
  RoleModelRouter({
    required this.router,
    required Map<GoalAiRole, List<ProviderEndpoint>> roleChains,
    this.rotateOn = const {429, 500, 502, 503, 0},
    this.retryBackoff = const [
      Duration(seconds: 2),
      Duration(seconds: 8),
      Duration(seconds: 30),
    ],
    this.onApiCallLogged,
  }) : _roleChains = {
         for (final e in roleChains.entries)
           e.key: List<ProviderEndpoint>.from(e.value),
       };

  final LlmRouter router;
  final Map<GoalAiRole, List<ProviderEndpoint>> _roleChains;
  final Set<int> rotateOn;
  final List<Duration> retryBackoff;
  final void Function(Map<String, dynamic> entry)? onApiCallLogged;

  final Map<GoalAiRole, int> _cursor = {
    GoalAiRole.worker: 0,
    GoalAiRole.supervisor: 0,
    GoalAiRole.verifier: 0,
  };
  final Map<GoalAiRole, bool> _rolePaused = {};
  final Map<String, int> _workerKeyOffsets = {};

  /// Returns the ordered endpoints for [role], offset for a specific [workerId]
  /// so concurrent Workers (`W1`, `W2`, `W3`) hit different keys first.
  List<ProviderEndpoint> endpointsFor(
    GoalAiRole role, {
    String? workerId,
  }) {
    final chain = _roleChains[role] ?? const [];
    if (chain.isEmpty) return const [];

    var startIdx = _cursor[role] ?? 0;
    if (role == GoalAiRole.worker && workerId != null) {
      final offset = _workerKeyOffsets.putIfAbsent(
        workerId,
        () => _workerKeyOffsets.length,
      );
      startIdx = (startIdx + offset) % chain.length;
    } else {
      startIdx = startIdx % chain.length;
    }

    final rotated = <ProviderEndpoint>[
      ...chain.sublist(startIdx),
      ...chain.sublist(0, startIdx),
    ];
    return rotated;
  }

  /// Ensures distinct first-choice providers across roles when possible.
  static Map<GoalAiRole, List<ProviderEndpoint>> buildDistinctChains(
    List<ProviderEndpoint> pool,
  ) {
    if (pool.isEmpty) {
      return const {
        GoalAiRole.worker: [],
        GoalAiRole.supervisor: [],
        GoalAiRole.verifier: [],
      };
    }

    List<ProviderEndpoint> rotateBy(int offset) {
      final start = offset % pool.length;
      return [...pool.sublist(start), ...pool.sublist(0, start)];
    }

    // Group distinct provider bases/names to spread first choices.
    final uniqueProviders = <String>[];
    for (final ep in pool) {
      if (!uniqueProviders.contains(ep.name)) {
        uniqueProviders.add(ep.name);
      }
    }

    if (uniqueProviders.length >= 3) {
      final supFirst = uniqueProviders[1];
      final verFirst = uniqueProviders[2];
      final supChain = [
        ...pool.where((e) => e.name == supFirst),
        ...pool.where((e) => e.name != supFirst),
      ];
      final verChain = [
        ...pool.where((e) => e.name == verFirst),
        ...pool.where((e) => e.name != verFirst),
      ];
      return {
        GoalAiRole.worker: List<ProviderEndpoint>.from(pool),
        GoalAiRole.supervisor: supChain,
        GoalAiRole.verifier: verChain,
      };
    }

    return {
      GoalAiRole.worker: rotateBy(0),
      GoalAiRole.supervisor: rotateBy(1),
      GoalAiRole.verifier: rotateBy(2),
    };
  }

  bool isRolePaused(GoalAiRole role) => _rolePaused[role] == true;

  void setRolePaused(GoalAiRole role, bool paused) {
    _rolePaused[role] = paused;
  }

  /// Advances round-robin cursor for [role] after a failure or rotation.
  void rotateRole(GoalAiRole role) {
    final len = _roleChains[role]?.length ?? 0;
    if (len <= 1) return;
    _cursor[role] = ((_cursor[role] ?? 0) + 1) % len;
  }

  /// Smallest `context_limit` among active endpoints for [role] (§7).
  int? smallestContextLimit(GoalAiRole role) {
    final chain = _roleChains[role] ?? const [];
    int? smallest;
    for (final ep in chain) {
      final limit = ep.contextLimit;
      if (limit != null && limit > 0) {
        if (smallest == null || limit < smallest) {
          smallest = limit;
        }
      }
    }
    return smallest;
  }

  /// Executes a role-bound completion with §8 retry ×3 (2s/8s/30s backoff) and
  /// key/provider rotation between attempts.
  Future<LlmResponse> completeForRole({
    required GoalAiRole role,
    required List<Map<String, dynamic>> messages,
    String? workerId,
    double? temperature,
    bool Function()? isCancelled,
    bool skipBackoffDelay = false,
  }) async {
    final endpoints = endpointsFor(role, workerId: workerId);
    if (endpoints.isEmpty) {
      throw StateError('No endpoints configured for role ${role.name}.');
    }

    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (isCancelled?.call() == true) {
        throw StateError('Cancelled by user.');
      }
      final started = DateTime.now();
      final active = endpointsFor(role, workerId: workerId);
      final ep = active.first;
      try {
        final resp = await router.chatCompletion(
          providers: active,
          messages: messages,
          enableStreaming: false,
          temperature: temperature,
          isCancelled: isCancelled,
        );
        final latencyMs = DateTime.now().difference(started).inMilliseconds;
        _rolePaused[role] = false;
        onApiCallLogged?.call({
          'ts': DateTime.now().toIso8601String(),
          'role': workerId != null ? '${role.name}:$workerId' : role.name,
          'model': resp.model,
          'key_alias': ep.keyAlias ?? ep.name,
          'latency_ms': latencyMs,
          'tokens': resp.promptTokens + resp.completionTokens,
          'status': 200,
          'retry': attempt,
        });
        return resp;
      } catch (e) {
        lastError = e;
        final latencyMs = DateTime.now().difference(started).inMilliseconds;
        final status = e is RateLimitExhaustedException
            ? 429
            : (e is HttpExceptionLike ? e.statusCode : 0);
        onApiCallLogged?.call({
          'ts': DateTime.now().toIso8601String(),
          'role': workerId != null ? '${role.name}:$workerId' : role.name,
          'model': ep.model,
          'key_alias': ep.keyAlias ?? ep.name,
          'latency_ms': latencyMs,
          'tokens': 0,
          'status': status,
          'retry': attempt,
          'error': e.toString(),
        });
        rotateRole(role);
        if (attempt < 2 && !skipBackoffDelay) {
          final delay =
              retryBackoff[attempt.clamp(0, retryBackoff.length - 1)];
          await Future<void>.delayed(delay);
        }
      }
    }

    _rolePaused[role] = true;
    throw lastError ??
        StateError('All keys exhausted for role ${role.name}.');
  }

  /// Probes a paused role to determine if auto-resume can proceed (§8).
  Future<bool> probeRoleKeys(GoalAiRole role) async {
    try {
      await completeForRole(
        role: role,
        messages: const [
          {'role': 'user', 'content': 'ping'},
        ],
        skipBackoffDelay: true,
      );
      _rolePaused[role] = false;
      return true;
    } catch (_) {
      return false;
    }
  }
}
