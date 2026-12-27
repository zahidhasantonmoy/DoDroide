import 'package:flutter/foundation.dart';

/// Cost/capability tier used across Model Router v2 and per-tier usage (§8).
enum ModelTier {
  strong,
  mid,
  cheap,
  local;

  static ModelTier fromString(String? raw) => switch (raw?.toLowerCase()) {
    'strong' => ModelTier.strong,
    'mid' => ModelTier.mid,
    'cheap' => ModelTier.cheap,
    'local' || 'slow' || 'slow_device' => ModelTier.local,
    _ => ModelTier.cheap,
  };
}

/// Normative task types routed by `task_routes` (§8).
enum RouterTaskType {
  plan('plan'),
  codeSimple('code_simple'),
  codeHard('code_hard'),
  summarize('summarize'),
  classifyInbox('classify_inbox'),
  diffReview('diff_review');

  const RouterTaskType(this.wireName);
  final String wireName;

  static RouterTaskType? fromWire(String? raw) {
    if (raw == null) return null;
    for (final t in RouterTaskType.values) {
      if (t.wireName == raw) return t;
    }
    return null;
  }
}

/// Trigger reasons allowed for the single-shot escalation cascade (§8).
enum EscalationTrigger {
  invalidJsonX2('invalid_json_x2'),
  verifyFailAfterRepair('verify_fail_after_repair'),
  timeout('timeout'),
  verdictQualityFail('verdict_quality_fail');

  const EscalationTrigger(this.wireName);
  final String wireName;

  static EscalationTrigger? fromWire(String? raw) {
    if (raw == null) return null;
    for (final t in EscalationTrigger.values) {
      if (t.wireName == raw) return t;
    }
    return null;
  }
}

@immutable
class RouterProviderConfig {
  const RouterProviderConfig({
    required this.id,
    required this.baseUrl,
    this.kind = 'openai_compat',
    this.keysPool = 0,
    this.healthIntervalSec = 0,
    this.isLocal = false,
    this.isPhoneLocal = false,
    this.label,
  });

  final String id;
  final String kind;
  final String baseUrl;
  final int keysPool;
  final int healthIntervalSec;
  final bool isLocal;
  final bool isPhoneLocal;
  final String? label;

  /// Never exposes credentialed URLs or keys over PC Mode / Web Remote (§2).
  Map<String, dynamic> toMaskedJson({required bool healthy}) {
    final uri = Uri.tryParse(baseUrl);
    final sanitizedHost = (uri != null && uri.host.isNotEmpty)
        ? '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}'
        : 'masked';
    return {
      'id': id,
      'kind': kind,
      'host': isLocal ? sanitizedHost : 'cloud (masked)',
      'isLocal': isLocal,
      'isPhoneLocal': isPhoneLocal,
      'keysPool': keysPool,
      'healthy': healthy,
      if (isPhoneLocal) 'tierNote': 'slow device',
    };
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'base_url': baseUrl,
    if (keysPool > 0) 'keys_pool': keysPool,
    if (healthIntervalSec > 0) 'health': '${healthIntervalSec}s',
    if (isLocal) 'is_local': true,
    if (isPhoneLocal) 'is_phone_local': true,
    if (label != null) 'label': label,
  };

  static RouterProviderConfig fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String?) ?? (json['name'] as String?) ?? 'provider';
    final baseUrl =
        (json['base_url'] as String?) ??
        (json['baseUrl'] as String?) ??
        'https://api.openai.com/v1';
    final lower = baseUrl.toLowerCase();
    final isPhoneLocal =
        json['is_phone_local'] == true ||
        lower.contains('127.0.0.1') ||
        lower.contains('localhost');
    final isLocal =
        json['is_local'] == true ||
        isPhoneLocal ||
        RegExp(r'http://(192\.168\.|10\.|172\.(1[6-9]|2\d|3[01])\.)')
            .hasMatch(lower);
    final healthRaw = (json['health'] as String?) ?? '';
    final healthSec =
        int.tryParse(healthRaw.replaceAll(RegExp(r'[^0-9]'), '')) ??
        (isLocal ? 60 : 0);

    return RouterProviderConfig(
      id: id,
      kind: (json['kind'] as String?) ?? 'openai_compat',
      baseUrl: baseUrl,
      keysPool: (json['keys_pool'] as num?)?.toInt() ?? 0,
      healthIntervalSec: healthSec,
      isLocal: isLocal,
      isPhoneLocal: isPhoneLocal,
      label: json['label'] as String?,
    );
  }
}

@immutable
class RouterModelConfig {
  const RouterModelConfig({
    required this.id,
    required this.provider,
    required this.model,
    required this.tier,
    this.contextLimit = 128000,
  });

  final String id;
  final String provider;
  final String model;
  final ModelTier tier;
  final int contextLimit;

  Map<String, dynamic> toJson() => {
    'id': id,
    'provider': provider,
    'model': model,
    'tier': tier.name,
    'context_limit': contextLimit,
  };

  static RouterModelConfig fromJson(Map<String, dynamic> json) =>
      RouterModelConfig(
        id: (json['id'] as String?) ?? (json['model'] as String?) ?? 'auto',
        provider: (json['provider'] as String?) ?? 'freellm',
        model: (json['model'] as String?) ?? 'auto',
        tier: ModelTier.fromString(json['tier'] as String?),
        contextLimit: (json['context_limit'] as num?)?.toInt() ?? 128000,
      );
}

@immutable
class TaskRouteConfig {
  const TaskRouteConfig({
    required this.model,
    this.fallback,
  });

  final String model;
  final String? fallback;

  Map<String, dynamic> toJson() => {
    'model': model,
    if (fallback != null) 'fallback': fallback,
  };

  static TaskRouteConfig fromJson(Map<String, dynamic> json) => TaskRouteConfig(
    model: (json['model'] as String?) ?? '',
    fallback: json['fallback'] as String?,
  );
}

@immutable
class RouterPolicyConfig {
  const RouterPolicyConfig({
    this.localFirstWhenPcOnSameWifi = true,
    this.escalateOn = const {
      'invalid_json_x2',
      'verify_fail_after_repair',
      'timeout',
      'verdict_quality_fail',
    },
    this.maxEscalations = 1,
    this.fallbackWhenPcOffline = const ['code-cheap'],
  });

  final bool localFirstWhenPcOnSameWifi;
  final Set<String> escalateOn;
  final int maxEscalations;
  final List<String> fallbackWhenPcOffline;

  RouterPolicyConfig copyWith({
    bool? localFirstWhenPcOnSameWifi,
    Set<String>? escalateOn,
    int? maxEscalations,
    List<String>? fallbackWhenPcOffline,
  }) => RouterPolicyConfig(
    localFirstWhenPcOnSameWifi:
        localFirstWhenPcOnSameWifi ?? this.localFirstWhenPcOnSameWifi,
    escalateOn: escalateOn ?? this.escalateOn,
    maxEscalations: maxEscalations ?? this.maxEscalations,
    fallbackWhenPcOffline: fallbackWhenPcOffline ?? this.fallbackWhenPcOffline,
  );

  Map<String, dynamic> toJson() => {
    'local_first_when_pc_on_same_wifi': localFirstWhenPcOnSameWifi,
    'escalate_on': escalateOn.toList(),
    'max_escalations': maxEscalations,
    'fallback_when_pc_offline': fallbackWhenPcOffline,
  };

  static RouterPolicyConfig fromJson(Map<String, dynamic> json) =>
      RouterPolicyConfig(
        localFirstWhenPcOnSameWifi:
            json['local_first_when_pc_on_same_wifi'] != false,
        escalateOn:
            (json['escalate_on'] as List?)?.whereType<String>().toSet() ??
            const {
              'invalid_json_x2',
              'verify_fail_after_repair',
              'timeout',
              'verdict_quality_fail',
            },
        maxEscalations: (json['max_escalations'] as num?)?.toInt() ?? 1,
        fallbackWhenPcOffline:
            (json['fallback_when_pc_offline'] as List?)
                ?.whereType<String>()
                .toList() ??
            const ['code-cheap'],
      );
}

/// Complete `router.json` v2 configuration (backward-compatible with v1).
@immutable
class RouterV2Config {
  const RouterV2Config({
    this.providers = const [],
    this.models = const [],
    this.roles = const {},
    this.taskRoutes = const {},
    this.policy = const RouterPolicyConfig(),
    this.rotation = 'round_robin',
    this.rotateOn = const {429, 500, 502, 503, 0},
  });

  final List<RouterProviderConfig> providers;
  final List<RouterModelConfig> models;
  final Map<String, List<String>> roles;
  final Map<String, TaskRouteConfig> taskRoutes;
  final RouterPolicyConfig policy;
  final String rotation;
  final Set<int> rotateOn;

  RouterModelConfig? modelById(String id) {
    for (final m in models) {
      if (m.id == id) return m;
    }
    return null;
  }

  RouterProviderConfig? providerById(String id) {
    for (final p in providers) {
      if (p.id == id) return p;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'configVersion': 2,
    'providers': [for (final p in providers) p.toJson()],
    'models': [for (final m in models) m.toJson()],
    'roles': {
      for (final e in roles.entries) e.key: {'chain': e.value},
    },
    'task_routes': {
      for (final e in taskRoutes.entries) e.key: e.value.toJson(),
    },
    'policy': policy.toJson(),
    'rotation': rotation,
    'rotate_on': rotateOn.map((c) => c == 0 ? 'timeout' : c).toList(),
  };

  /// Default v2 config matching the normative spec (§8).
  factory RouterV2Config.defaults() => const RouterV2Config(
    providers: [
      RouterProviderConfig(
        id: 'freellm',
        baseUrl: 'https://api.openai.com/v1',
        keysPool: 20,
      ),
      RouterProviderConfig(
        id: 'ollama-pc',
        baseUrl: 'http://192.168.1.20:11434/v1',
        healthIntervalSec: 60,
        isLocal: true,
        label: 'Ollama (PC)',
      ),
      RouterProviderConfig(
        id: 'lmstudio-pc',
        baseUrl: 'http://192.168.1.20:1234/v1',
        healthIntervalSec: 60,
        isLocal: true,
        label: 'LM Studio (PC)',
      ),
      RouterProviderConfig(
        id: 'termux-local',
        baseUrl: 'http://127.0.0.1:8080/v1',
        healthIntervalSec: 60,
        isLocal: true,
        isPhoneLocal: true,
        label: 'Termux llama.cpp (slow device)',
      ),
    ],
    models: [
      RouterModelConfig(
        id: 'plan-strong',
        provider: 'freellm',
        model: 'deepseek-chat',
        tier: ModelTier.strong,
        contextLimit: 128000,
      ),
      RouterModelConfig(
        id: 'code-cheap',
        provider: 'freellm',
        model: 'deepseek-coder',
        tier: ModelTier.cheap,
        contextLimit: 128000,
      ),
      RouterModelConfig(
        id: 'mid-review',
        provider: 'freellm',
        model: 'deepseek-chat',
        tier: ModelTier.mid,
        contextLimit: 128000,
      ),
      RouterModelConfig(
        id: 'local-qwen',
        provider: 'ollama-pc',
        model: 'qwen2.5-coder:14b',
        tier: ModelTier.local,
        contextLimit: 32768,
      ),
      RouterModelConfig(
        id: 'local-tiny',
        provider: 'lmstudio-pc',
        model: 'qwen2.5:3b',
        tier: ModelTier.local,
        contextLimit: 16384,
      ),
    ],
    roles: {
      'supervisor': ['plan-strong'],
      'verifier': ['mid-review'],
      'worker': ['code-cheap', 'local-qwen'],
    },
    taskRoutes: {
      'plan': TaskRouteConfig(model: 'plan-strong'),
      'code_simple': TaskRouteConfig(model: 'code-cheap'),
      'code_hard': TaskRouteConfig(model: 'plan-strong'),
      'summarize': TaskRouteConfig(model: 'local-tiny', fallback: 'code-cheap'),
      'classify_inbox': TaskRouteConfig(model: 'local-tiny', fallback: 'rules'),
      'diff_review': TaskRouteConfig(model: 'mid-review'),
    },
  );

  /// Parses v2 or migrates legacy v1 `router.json` seamlessly.
  static RouterV2Config fromJson(Map<String, dynamic> json) {
    final isV2 =
        json.containsKey('task_routes') ||
        json.containsKey('models') ||
        (json['configVersion'] as int? ?? 1) >= 2;
    if (!isV2) {
      return RouterV2Config.defaults();
    }

    final rawProviders = (json['providers'] as List?) ?? const [];
    final providers = [
      for (final item in rawProviders)
        if (item is Map)
          RouterProviderConfig.fromJson(item.cast<String, dynamic>()),
    ];

    final rawModels = (json['models'] as List?) ?? const [];
    final models = [
      for (final item in rawModels)
        if (item is Map)
          RouterModelConfig.fromJson(item.cast<String, dynamic>()),
    ];

    final rawRoles = (json['roles'] as Map?) ?? const {};
    final roles = <String, List<String>>{};
    for (final e in rawRoles.entries) {
      final val = e.value;
      if (val is Map && val['chain'] is List) {
        roles[e.key.toString()] =
            (val['chain'] as List).whereType<String>().toList();
      } else if (val is List) {
        roles[e.key.toString()] = val.whereType<String>().toList();
      }
    }

    final rawRoutes = (json['task_routes'] as Map?) ?? const {};
    final taskRoutes = <String, TaskRouteConfig>{};
    for (final e in rawRoutes.entries) {
      if (e.value is Map) {
        taskRoutes[e.key.toString()] = TaskRouteConfig.fromJson(
          (e.value as Map).cast<String, dynamic>(),
        );
      }
    }

    final policy = json['policy'] is Map
        ? RouterPolicyConfig.fromJson(
            (json['policy'] as Map).cast<String, dynamic>(),
          )
        : const RouterPolicyConfig();

    final rawRotateOn = (json['rotate_on'] as List?) ?? const [];
    final rotateOn = <int>{};
    for (final item in rawRotateOn) {
      if (item is int) {
        rotateOn.add(item);
      } else if (item == 'timeout') {
        rotateOn.add(0);
      }
    }

    return RouterV2Config(
      providers: providers,
      models: models,
      roles: roles,
      taskRoutes: taskRoutes,
      policy: policy,
      rotation: (json['rotation'] as String?) ?? 'round_robin',
      rotateOn: rotateOn.isEmpty ? const {429, 500, 502, 503, 0} : rotateOn,
    );
  }
}
