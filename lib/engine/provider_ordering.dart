import 'agent_mode.dart';
import 'llm_router.dart';

/// Reorders providers to match `router.fallbackOrder`.
///
/// Names listed there come first, in that order; anything unlisted keeps its
/// relative order behind them, so a stale entry cannot drop a live provider.
/// The setting was validated and saved but never applied: providers were tried
/// in declaration order whatever the order said.
List<ProviderEndpoint> applyFallbackOrder(
  List<ProviderEndpoint> providers,
  List<String>? order,
) {
  if (order == null || order.isEmpty || providers.length < 2) return providers;
  final remaining = List<ProviderEndpoint>.from(providers);
  final ordered = <ProviderEndpoint>[];
  for (final name in order) {
    final idx = remaining.indexWhere((p) => p.name == name);
    if (idx != -1) ordered.add(remaining.removeAt(idx));
  }
  return [...ordered, ...remaining];
}

/// Applies `router.planningModel` when the agent is planning.
///
/// The setting was editable in Settings and written to router.json, but the
/// engine never read it, so Plan mode ran on the same model as everything
/// else. `auto` or an empty value means "no override".
List<ProviderEndpoint> applyPlanningModel(
  List<ProviderEndpoint> providers,
  AgentMode mode,
  String? planningModel,
) {
  if (mode != AgentMode.planning) return providers;
  final model = planningModel?.trim();
  if (model == null || model.isEmpty || model == 'auto') return providers;
  return [
    for (final p in providers)
      ProviderEndpoint(
        name: p.name,
        baseUrl: p.baseUrl,
        model: model,
        apiKey: p.apiKey,
        tier: p.tier,
        fallbackModels: p.fallbackModels,
        supportsTools: p.supportsTools,
        supportsVision: p.supportsVision,
      ),
  ];
}
