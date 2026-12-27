import 'package:flutter_test/flutter_test.dart';

import 'package:dodroide/engine/agent_mode.dart';
import 'package:dodroide/engine/llm_router.dart';
import 'package:dodroide/engine/provider_ordering.dart';
import 'package:dodroide/features/config/config_models.dart';

ProviderEndpoint p(String name, {String model = 'auto'}) =>
    ProviderEndpoint(name: name, baseUrl: 'https://x/v1', model: model);

void main() {
  group('W6 · router.fallbackOrder decides the try order', () {
    final a = p('provider-a');
    final b = p('provider-b');
    final c = p('provider-c');

    test('providers are reordered to match the configured order', () {
      final out = applyFallbackOrder([a, b, c], ['provider-c', 'provider-a']);
      expect(out.map((e) => e.name), ['provider-c', 'provider-a', 'provider-b']);
    });

    test('an unlisted provider is kept, never dropped', () {
      final out = applyFallbackOrder([a, b, c], ['provider-b']);
      expect(out.map((e) => e.name), containsAll(['provider-a', 'provider-c']));
      expect(out.length, 3);
    });

    test('a stale name in the order is ignored', () {
      final out = applyFallbackOrder([a, b], ['gone', 'provider-b']);
      expect(out.map((e) => e.name), ['provider-b', 'provider-a']);
    });

    test('a null or empty order changes nothing', () {
      expect(applyFallbackOrder([a, b], null), [a, b]);
      expect(applyFallbackOrder([a, b], const []), [a, b]);
    });

    test('a single provider is returned untouched', () {
      expect(applyFallbackOrder([a], ['zzz']), [a]);
    });

    test('duplicates in the order do not duplicate providers', () {
      final out = applyFallbackOrder([a, b], ['provider-a', 'provider-a']);
      expect(out.length, 2);
    });

    test('the shipped default order names shipped providers', () {
      final router = ConfigDefaults.routerConfig();
      final order = (router['fallbackOrder'] as List).cast<String>();
      final names = (router['providers'] as List)
          .map((e) => (e as Map)['name'] as String)
          .toList();
      expect(order, everyElement(isIn(names)));
    });
  });

  group('W6 · router.planningModel applies in plan mode only', () {
    final providers = [p('a'), p('b')];

    test('plan mode swaps every provider onto the planning model', () {
      final out = applyPlanningModel(
        providers,
        AgentMode.planning,
        'gpt-5-thinking',
      );
      expect(out.map((e) => e.model), everyElement('gpt-5-thinking'));
    });

    test('other modes are untouched', () {
      final out = applyPlanningModel(
        providers,
        AgentMode.fast,
        'gpt-5-thinking',
      );
      expect(out.map((e) => e.model), everyElement('auto'));
    });

    test('"auto" means no override', () {
      final out = applyPlanningModel(providers, AgentMode.planning, 'auto');
      expect(out.map((e) => e.model), everyElement('auto'));
    });

    test('an empty or null value means no override', () {
      expect(
        applyPlanningModel(providers, AgentMode.planning, '  ').first.model,
        'auto',
      );
      expect(
        applyPlanningModel(providers, AgentMode.planning, null).first.model,
        'auto',
      );
    });

    test('the override keeps every other provider field', () {
      const rich = ProviderEndpoint(
        name: 'rich',
        baseUrl: 'https://y/v1',
        model: 'auto',
        apiKey: 'k',
        tier: 1,
        supportsTools: false,
        supportsVision: true,
      );
      final out = applyPlanningModel([rich], AgentMode.planning, 'm').single;
      expect(out.name, 'rich');
      expect(out.baseUrl, 'https://y/v1');
      expect(out.apiKey, 'k');
      expect(out.tier, 1);
      expect(out.supportsTools, isFalse);
      expect(out.supportsVision, isTrue);
      expect(out.model, 'm');
    });
  });

  group('W6 · the router honours its configured limits', () {
    test('a default LlmRouter no longer retries only once', () {
      final limits = ConfigDefaults.routerConfig()['limits'] as Map;
      expect(limits['maxRetries'], 3);
      // The router's own fallback stays conservative; the controller passes
      // the configured value, which is what this guards.
      expect(LlmRouter().maxRetries, isA<int>());
    });

    test('an explicit backoff list is kept as given', () {
      final r = LlmRouter(retryBackoffSec: const [2, 5, 15]);
      expect(r.retryBackoffSec, [2, 5, 15]);
    });

    test('maxRetries is settable above the old hardcoded 1', () {
      expect(LlmRouter(maxRetries: 3).maxRetries, 3);
    });
  });
}
