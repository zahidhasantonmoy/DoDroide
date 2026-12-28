import 'package:dodroide/engine/agent_mode.dart';
import 'package:dodroide/engine/api_warmup_service.dart';
import 'package:dodroide/engine/llm_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ApiWarmupController probes once, demotes dead keys, and ranks per mode', () async {
    final endpoints = [
      const ProviderEndpoint(
        name: 'dead-fast',
        baseUrl: 'https://dead.example/v1',
        model: 'm1',
        tier: 1,
      ),
      const ProviderEndpoint(
        name: 'healthy-strong-slow',
        baseUrl: 'https://strong.example/v1',
        model: 'm2',
        tier: 1,
      ),
      const ProviderEndpoint(
        name: 'healthy-fast-mid',
        baseUrl: 'https://fast.example/v1',
        model: 'm3',
        tier: 2,
      ),
    ];

    final container = ProviderContainer(
      overrides: [
        apiWarmupControllerProvider.overrideWith(
          () => ApiWarmupController(
            probeOverride: (ep) async => ApiProbeResult(
              providerName: ep.name,
              platform: ep.name,
              model: ep.model,
              tier: ep.tier,
              healthy: ep.name != 'dead-fast',
              latencyMs: ep.name == 'healthy-fast-mid' ? 120 : 640,
              statusCode: ep.name == 'dead-fast' ? 401 : 200,
              checkedAt: DateTime.now(),
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(apiWarmupControllerProvider.notifier);
    final res = await notifier.recheckAll(overrideEndpoints: endpoints);
    expect(res.completedOnce, isTrue);
    expect(res.totalCount, 3);
    expect(res.healthyCount, 2);
    expect(res.fastestLatencyMs, 120);

    // Ask/Build prefers fastest healthy first, dead last.
    final askRanked = notifier.rankForMode(endpoints, AgentMode.ask);
    expect(askRanked.first.name, 'healthy-fast-mid');
    expect(askRanked.last.name, 'dead-fast');

    // Plan/Goal prefers strongest healthy tier first, dead last.
    final planRanked = notifier.rankForMode(endpoints, AgentMode.planning);
    expect(planRanked.first.name, 'healthy-strong-slow');
    expect(planRanked.last.name, 'dead-fast');

    // Runtime demotion moves a previously healthy endpoint to the end.
    notifier.markUnhealthy('healthy-fast-mid', reason: 'HTTP 429', statusCode: 429);
    final afterDemote = notifier.rankForMode(endpoints, AgentMode.ask);
    expect(afterDemote.first.name, 'healthy-strong-slow');
  });
}
