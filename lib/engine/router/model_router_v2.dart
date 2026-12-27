import 'provider_health_monitor.dart';
import 'router_v2_models.dart';
import 'task_complexity_classifier.dart';

/// Result of resolving a model chain for a caller's task (§8).
class ResolvedModelDecision {
  const ResolvedModelDecision({
    required this.taskType,
    required this.primaryModelId,
    required this.tier,
    required this.providerId,
    required this.chain,
    required this.usedLocalFirst,
    required this.fallbackToRules,
    this.reason = '',
  });

  final RouterTaskType taskType;
  final String primaryModelId;
  final ModelTier tier;
  final String providerId;
  final List<RouterModelConfig> chain;
  final bool usedLocalFirst;
  final bool fallbackToRules;
  final String reason;
}

/// Resolution + single-shot escalation engine for Model Router v2 (§8).
///
/// Resolution order:
/// 1. Caller's `task_type` (or pure-code [TaskComplexityClassifier])
/// 2. `task_routes[task_type]`
/// 3. `local_first_when_pc_on_same_wifi` for eligible low-cost tasks
/// 4. Role chain fallback
/// 5. Health check (skip offline PC providers, log & use `fallback_when_pc_offline`)
/// 6. **Escalation cascade**: max `max_escalations` (default 1) per site, only on
///    `invalid_json_x2`, `verify_fail_after_repair`, `timeout`, `verdict_quality_fail`.
class ModelRouterV2 {
  ModelRouterV2({
    required this.config,
    required this.healthMonitor,
    this.classifier = const TaskComplexityClassifier(),
    this.onLog,
  });

  final RouterV2Config config;
  final ProviderHealthMonitor healthMonitor;
  final TaskComplexityClassifier classifier;
  final void Function(String line)? onLog;

  /// Tracks escalation count per site key (e.g., `task:T3`).
  final Map<String, int> _escalationsBySite = {};
  int _totalEscalations = 0;

  int get totalEscalations => _totalEscalations;

  int escalationsForSite(String siteKey) => _escalationsBySite[siteKey] ?? 0;

  /// Resolves the ordered model chain for [taskType] (or classifies from task metadata).
  ResolvedModelDecision resolve({
    RouterTaskType? taskType,
    String? role,
    String? taskTitle,
    String taskDetail = '',
    List<String> lockedFiles = const [],
    List<String> deps = const [],
    int estimatedDiffLines = 0,
  }) {
    var effectiveType = taskType;
    var reason = '';

    if (effectiveType == null && taskTitle != null) {
      final cls = classifier.classify(
        title: taskTitle,
        detail: taskDetail,
        lockedFiles: lockedFiles,
        deps: deps,
        estimatedDiffLines: estimatedDiffLines,
      );
      effectiveType = cls.taskType;
      reason = cls.toLogSummary();
      onLog?.call(reason);
    }
    effectiveType ??= RouterTaskType.codeSimple;

    final route = config.taskRoutes[effectiveType.wireName];
    final candidateIds = <String>[];
    var usedLocalFirst = false;

    // Local-first preference when PC provider is healthy on same WiFi.
    if (config.policy.localFirstWhenPcOnSameWifi &&
        (effectiveType == RouterTaskType.summarize ||
            effectiveType == RouterTaskType.classifyInbox ||
            effectiveType == RouterTaskType.codeSimple)) {
      final localModel = _findHealthyLocalModel(
        preferTiny: effectiveType != RouterTaskType.codeSimple,
      );
      if (localModel != null) {
        candidateIds.add(localModel.id);
        usedLocalFirst = true;
      }
    }

    if (route != null && route.model.isNotEmpty) {
      if (!candidateIds.contains(route.model)) candidateIds.add(route.model);
      if (route.fallback != null &&
          route.fallback != 'rules' &&
          !candidateIds.contains(route.fallback)) {
        candidateIds.add(route.fallback!);
      }
    }

    if (role != null && config.roles.containsKey(role)) {
      for (final mId in config.roles[role]!) {
        if (!candidateIds.contains(mId)) candidateIds.add(mId);
      }
    }

    for (final fb in config.policy.fallbackWhenPcOffline) {
      if (!candidateIds.contains(fb)) candidateIds.add(fb);
    }

    // Filter out unreachable local providers.
    final healthyChain = <RouterModelConfig>[];
    for (final id in candidateIds) {
      final m = config.modelById(id);
      if (m == null) continue;
      final prov = config.providerById(m.provider);
      final isLocal = prov?.isLocal ?? (m.tier == ModelTier.local);
      if (isLocal && !healthMonitor.isHealthy(m.provider, defaultValue: false)) {
        onLog?.call(
          'router_v2: skipping offline local provider=${m.provider} model=${m.id}',
        );
        continue;
      }
      healthyChain.add(m);
    }

    if (healthyChain.isEmpty && route?.fallback == 'rules') {
      return ResolvedModelDecision(
        taskType: effectiveType,
        primaryModelId: 'rules',
        tier: ModelTier.local,
        providerId: 'rules',
        chain: const [],
        usedLocalFirst: false,
        fallbackToRules: true,
        reason: 'All providers unavailable; using rule-based fallback',
      );
    }

    if (healthyChain.isEmpty && config.models.isNotEmpty) {
      // Fall back to first non-local model if available.
      final cloudFallback = config.models.where((m) {
        final p = config.providerById(m.provider);
        return !(p?.isLocal ?? false);
      });
      if (cloudFallback.isNotEmpty) {
        healthyChain.add(cloudFallback.first);
      } else {
        healthyChain.add(config.models.first);
      }
    }

    final primary = healthyChain.isNotEmpty
        ? healthyChain.first
        : const RouterModelConfig(
            id: 'auto',
            provider: 'freellm',
            model: 'auto',
            tier: ModelTier.cheap,
          );

    return ResolvedModelDecision(
      taskType: effectiveType,
      primaryModelId: primary.id,
      tier: primary.tier,
      providerId: primary.provider,
      chain: healthyChain,
      usedLocalFirst: usedLocalFirst && primary.tier == ModelTier.local,
      fallbackToRules: false,
      reason: reason,
    );
  }

  /// Attempts a single-shot escalation from [fromModelId] for [siteKey] when
  /// [trigger] is enabled in `policy.escalate_on`.
  ///
  /// Returns the target [RouterModelConfig] or `null` if capped / not eligible.
  RouterModelConfig? tryEscalate({
    required String siteKey,
    required String fromModelId,
    required EscalationTrigger trigger,
  }) {
    if (!config.policy.escalateOn.contains(trigger.wireName)) {
      return null;
    }
    final used = _escalationsBySite[siteKey] ?? 0;
    if (used >= config.policy.maxEscalations) {
      return null;
    }

    final fromModel = config.modelById(fromModelId);
    final fromTier = fromModel?.tier ?? ModelTier.cheap;

    // Escalate strictly upwards toward strong -> mid.
    RouterModelConfig? target;
    if (fromTier != ModelTier.strong) {
      final strongs = config.models.where((m) => m.tier == ModelTier.strong);
      if (strongs.isNotEmpty) {
        target = strongs.first;
      } else {
        final mids = config.models.where((m) => m.tier == ModelTier.mid);
        if (mids.isNotEmpty) target = mids.first;
      }
    }
    if (target == null || target.id == fromModelId) return null;

    _escalationsBySite[siteKey] = used + 1;
    _totalEscalations++;
    onLog?.call(
      'escalated: $fromModelId→${target.id}, reason=${trigger.wireName} (site=$siteKey)',
    );
    return target;
  }

  /// Returns a strictly masked, read-only summary for the Web Remote UI (§2, §8).
  Map<String, dynamic> toMaskedSummary() {
    return {
      'providers': [
        for (final p in config.providers)
          p.toMaskedJson(
            healthy: p.isLocal
                ? healthMonitor.isHealthy(p.id, defaultValue: false)
                : true,
          ),
      ],
      'models': [
        for (final m in config.models)
          {
            'id': m.id,
            'provider': m.provider,
            'model': m.model,
            'tier': m.tier.name,
            'contextLimit': m.contextLimit,
          },
      ],
      'roles': config.roles,
      'taskRoutes': {
        for (final e in config.taskRoutes.entries) e.key: e.value.toJson(),
      },
      'policy': config.policy.toJson(),
      'totalEscalations': _totalEscalations,
    };
  }

  RouterModelConfig? _findHealthyLocalModel({required bool preferTiny}) {
    final locals = config.models.where((m) {
      final p = config.providerById(m.provider);
      final isLocal = p?.isLocal ?? (m.tier == ModelTier.local);
      return isLocal && healthMonitor.isHealthy(m.provider, defaultValue: false);
    }).toList();
    if (locals.isEmpty) return null;
    if (preferTiny) {
      final tiny = locals.where((m) => m.id.contains('tiny'));
      if (tiny.isNotEmpty) return tiny.first;
    } else {
      final coder = locals.where((m) => m.model.contains('coder'));
      if (coder.isNotEmpty) return coder.first;
    }
    return locals.first;
  }
}
