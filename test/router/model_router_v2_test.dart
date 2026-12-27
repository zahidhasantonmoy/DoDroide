import 'package:flutter_test/flutter_test.dart';
import 'package:dodroide/engine/router/model_router_v2.dart';
import 'package:dodroide/engine/router/provider_health_monitor.dart';
import 'package:dodroide/engine/router/router_v2_models.dart';
import 'package:dodroide/engine/router/task_complexity_classifier.dart';
import 'package:dodroide/features/usage/usage_models.dart';

void main() {
  group('TaskComplexityClassifier', () {
    const clf = TaskComplexityClassifier();

    test('classifies simple single-file edits as code_simple', () {
      final res = clf.classify(
        title: 'Add helper method',
        lockedFiles: const ['lib/a.dart'],
        deps: const ['T1'],
        estimatedDiffLines: 40,
      );
      expect(res.taskType, RouterTaskType.codeSimple);
    });

    test('classifies hard tasks by locked_files, diff, deps, or keyword', () {
      expect(
        clf.classify(
          title: 'Update',
          lockedFiles: const ['a', 'b', 'c', 'd'],
        ).taskType,
        RouterTaskType.codeHard,
      );
      expect(
        clf.classify(title: 'Update', estimatedDiffLines: 250).taskType,
        RouterTaskType.codeHard,
      );
      expect(
        clf.classify(title: 'Update', deps: const ['T1', 'T2', 'T3']).taskType,
        RouterTaskType.codeHard,
      );
      expect(
        clf.classify(title: 'Refactor auth module').taskType,
        RouterTaskType.codeHard,
      );
    });
  });

  group('ModelRouterV2', () {
    test('uses local-first PC provider when healthy and falls back when offline', () {
      final logs = <String>[];
      final health = ProviderHealthMonitor();
      final cfg = RouterV2Config.defaults();
      final router = ModelRouterV2(
        config: cfg,
        healthMonitor: health,
        onLog: logs.add,
      );

      // PC healthy -> summarize hits local-tiny (lmstudio-pc).
      health.setHealthForTest('lmstudio-pc', true);
      health.setHealthForTest('ollama-pc', true);
      final localSum = router.resolve(taskType: RouterTaskType.summarize);
      expect(localSum.primaryModelId, 'local-tiny');
      expect(localSum.providerId, 'lmstudio-pc');
      expect(localSum.usedLocalFirst, isTrue);

      // PC offline -> summarize falls back to cloud code-cheap.
      health.setHealthForTest('lmstudio-pc', false);
      health.setHealthForTest('ollama-pc', false);
      final cloudSum = router.resolve(taskType: RouterTaskType.summarize);
      expect(cloudSum.primaryModelId, 'code-cheap');
      expect(cloudSum.providerId, 'freellm');
      expect(cloudSum.usedLocalFirst, isFalse);

      // classify_inbox falls back to rules when local & fallback unavailable.
      final rulesOnly = RouterV2Config(
        providers: cfg.providers,
        models: const [
          RouterModelConfig(
            id: 'local-tiny',
            provider: 'lmstudio-pc',
            model: 'qwen2.5:3b',
            tier: ModelTier.local,
          ),
        ],
        taskRoutes: const {
          'classify_inbox': TaskRouteConfig(
            model: 'local-tiny',
            fallback: 'rules',
          ),
        },
        policy: const RouterPolicyConfig(fallbackWhenPcOffline: []),
      );
      final r2 = ModelRouterV2(config: rulesOnly, healthMonitor: health);
      expect(
        r2.resolve(taskType: RouterTaskType.classifyInbox).fallbackToRules,
        isTrue,
      );
    });

    test('escalation cascade fires at most once per site and logs decision', () {
      final logs = <String>[];
      final health = ProviderHealthMonitor();
      final router = ModelRouterV2(
        config: RouterV2Config.defaults(),
        healthMonitor: health,
        onLog: logs.add,
      );

      final first = router.tryEscalate(
        siteKey: 'task:T2',
        fromModelId: 'code-cheap',
        trigger: EscalationTrigger.invalidJsonX2,
      );
      expect(first, isNotNull);
      expect(first!.id, 'plan-strong');
      expect(router.totalEscalations, 1);
      expect(
        logs.any((l) => l.contains('escalated: code-cheap→plan-strong')),
        isTrue,
      );

      // Second escalation for the same site is blocked by max_escalations=1.
      final second = router.tryEscalate(
        siteKey: 'task:T2',
        fromModelId: 'code-cheap',
        trigger: EscalationTrigger.timeout,
      );
      expect(second, isNull);
      expect(router.totalEscalations, 1);
    });

    test('UsageLog tracks per-tier totals cleanly', () {
      var log = const UsageLog();
      log = log.record(
        provider: 'freellm',
        model: 'deepseek-chat',
        tier: 'strong',
        promptTokens: 100,
        completionTokens: 50,
      );
      log = log.record(
        provider: 'ollama-pc',
        model: 'qwen2.5-coder:14b',
        tier: 'local',
        promptTokens: 200,
        completionTokens: 100,
      );
      expect(log.byTier['strong'], 150);
      expect(log.byTier['local'], 300);
      expect(log.byTier['cheap'], 0);
    });
  });
}
