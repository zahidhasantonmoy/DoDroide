import 'package:flutter/foundation.dart';

/// Per-model USD price per 1M input / output tokens (`Settings → Autopilot → Cost guardrail`).
@immutable
class ModelPriceEntry {
  const ModelPriceEntry({
    required this.modelId,
    required this.inputPerMillionUsd,
    required this.outputPerMillionUsd,
    this.isFreePool = false,
  });

  final String modelId;
  final double inputPerMillionUsd;
  final double outputPerMillionUsd;
  final bool isFreePool;

  double estimateUsd({required int promptTokens, required int completionTokens}) {
    if (isFreePool) return 0.0;
    return (promptTokens / 1000000.0) * inputPerMillionUsd +
        (completionTokens / 1000000.0) * outputPerMillionUsd;
  }

  Map<String, dynamic> toJson() => {
    'model_id': modelId,
    'input_per_1m': inputPerMillionUsd,
    'output_per_1m': outputPerMillionUsd,
    'is_free_pool': isFreePool,
  };

  factory ModelPriceEntry.fromJson(Map<String, dynamic> json) => ModelPriceEntry(
    modelId: (json['model_id'] ?? '').toString(),
    inputPerMillionUsd: (json['input_per_1m'] as num?)?.toDouble() ?? 0.0,
    outputPerMillionUsd: (json['output_per_1m'] as num?)?.toDouble() ?? 0.0,
    isFreePool: json['is_free_pool'] == true,
  );
}

@immutable
class CostGuardrailConfig {
  const CostGuardrailConfig({
    this.perGoalCapUsd = 0.50,
    this.dailyCapUsd = 2.00,
    this.warningRatio = 0.80,
    this.priceTable = defaultPriceTable,
  });

  final double perGoalCapUsd; // 0 = off
  final double dailyCapUsd; // 0 = off
  final double warningRatio;
  final Map<String, ModelPriceEntry> priceTable;

  static const Map<String, ModelPriceEntry> defaultPriceTable = {
    'freellm': ModelPriceEntry(
      modelId: 'freellm',
      inputPerMillionUsd: 0.0,
      outputPerMillionUsd: 0.0,
      isFreePool: true,
    ),
    'ollama-pc': ModelPriceEntry(
      modelId: 'ollama-pc',
      inputPerMillionUsd: 0.0,
      outputPerMillionUsd: 0.0,
      isFreePool: true,
    ),
    'lmstudio-pc': ModelPriceEntry(
      modelId: 'lmstudio-pc',
      inputPerMillionUsd: 0.0,
      outputPerMillionUsd: 0.0,
      isFreePool: true,
    ),
    'local-qwen': ModelPriceEntry(
      modelId: 'local-qwen',
      inputPerMillionUsd: 0.0,
      outputPerMillionUsd: 0.0,
      isFreePool: true,
    ),
    'local-tiny': ModelPriceEntry(
      modelId: 'local-tiny',
      inputPerMillionUsd: 0.0,
      outputPerMillionUsd: 0.0,
      isFreePool: true,
    ),
  };

  CostGuardrailConfig copyWith({
    double? perGoalCapUsd,
    double? dailyCapUsd,
    Map<String, ModelPriceEntry>? priceTable,
  }) => CostGuardrailConfig(
    perGoalCapUsd: (perGoalCapUsd ?? this.perGoalCapUsd).clamp(0.0, 1000.0),
    dailyCapUsd: (dailyCapUsd ?? this.dailyCapUsd).clamp(0.0, 5000.0),
    warningRatio: warningRatio,
    priceTable: priceTable ?? this.priceTable,
  );
}

@immutable
class CostStatus {
  const CostStatus({
    required this.goalSpendUsd,
    required this.dailySpendUsd,
    required this.perGoalCapUsd,
    required this.dailyCapUsd,
    required this.isWarning,
    required this.isGoalCapExceeded,
    required this.isDailyCapExceeded,
    required this.hasUnknownPrices,
    required this.allFreePool,
  });

  final double goalSpendUsd;
  final double dailySpendUsd;
  final double perGoalCapUsd;
  final double dailyCapUsd;
  final bool isWarning;
  final bool isGoalCapExceeded;
  final bool isDailyCapExceeded;
  final bool hasUnknownPrices;
  final bool allFreePool;

  bool get shouldPause => isGoalCapExceeded || isDailyCapExceeded;

  double get goalRatio =>
      perGoalCapUsd <= 0 ? 0.0 : (goalSpendUsd / perGoalCapUsd).clamp(0.0, 1.0);

  String get displayCostLabel {
    if (allFreePool && goalSpendUsd == 0.0) return r'$0.00 — free pool';
    if (hasUnknownPrices && goalSpendUsd == 0.0) return 'unknown — tokens only';
    return '\$${goalSpendUsd.toStringAsFixed(2)}';
  }
}

/// Evaluates spend caps, 80% warnings, and budget-aware escalation gates (§G).
class CostGuardrail {
  CostGuardrail({CostGuardrailConfig? config})
    : config = config ?? const CostGuardrailConfig();

  CostGuardrailConfig config;

  /// Estimates cost for one model call; returns `null` when model price is unknown.
  double? estimateCallCost({
    required String modelId,
    required String providerId,
    required int promptTokens,
    required int completionTokens,
  }) {
    final entry =
        config.priceTable[modelId] ?? config.priceTable[providerId];
    if (entry == null) return null;
    return entry.estimateUsd(
      promptTokens: promptTokens,
      completionTokens: completionTokens,
    );
  }

  /// Evaluates current goal + daily spend against configured caps.
  CostStatus evaluate({
    required double goalSpendUsd,
    required double dailySpendUsd,
    bool hasUnknownPrices = false,
    bool allFreePool = true,
  }) {
    const eps = 1e-9;
    final goalExceeded =
        config.perGoalCapUsd > 0 && (goalSpendUsd + eps) >= config.perGoalCapUsd;
    final dailyExceeded =
        config.dailyCapUsd > 0 && (dailySpendUsd + eps) >= config.dailyCapUsd;
    final goalWarn =
        config.perGoalCapUsd > 0 &&
        (goalSpendUsd + eps) >= config.perGoalCapUsd * config.warningRatio;
    final dailyWarn =
        config.dailyCapUsd > 0 &&
        (dailySpendUsd + eps) >= config.dailyCapUsd * config.warningRatio;

    return CostStatus(
      goalSpendUsd: goalSpendUsd,
      dailySpendUsd: dailySpendUsd,
      perGoalCapUsd: config.perGoalCapUsd,
      dailyCapUsd: config.dailyCapUsd,
      isWarning: goalWarn || dailyWarn,
      isGoalCapExceeded: goalExceeded,
      isDailyCapExceeded: dailyExceeded,
      hasUnknownPrices: hasUnknownPrices,
      allFreePool: allFreePool,
    );
  }

  /// Budget-aware routing check before an escalation cascade step (§G).
  /// Returns `false` if escalating would push projected spend over `perGoalCapUsd`.
  bool canAffordEscalation({
    required double currentGoalSpendUsd,
    required String targetModelId,
    required String targetProviderId,
    int projectedPromptTokens = 4000,
    int projectedCompletionTokens = 1500,
  }) {
    if (config.perGoalCapUsd <= 0) return true;
    final est = estimateCallCost(
      modelId: targetModelId,
      providerId: targetProviderId,
      promptTokens: projectedPromptTokens,
      completionTokens: projectedCompletionTokens,
    );
    if (est == null || est == 0.0) return true;
    return (currentGoalSpendUsd + est) <= config.perGoalCapUsd;
  }

  /// Raises per-goal cap for `"Resume with higher cap"` (default +\$0.50).
  void raiseGoalCap({double deltaUsd = 0.50, double? customCapUsd}) {
    final next = customCapUsd ?? (config.perGoalCapUsd + deltaUsd);
    config = config.copyWith(perGoalCapUsd: next);
  }
}
