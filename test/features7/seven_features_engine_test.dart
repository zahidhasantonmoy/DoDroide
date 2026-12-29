import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:dodroide/engine/goal/battery_policy.dart';
import 'package:dodroide/engine/goal/curator.dart';
import 'package:dodroide/engine/goal/diff_gate.dart';
import 'package:dodroide/engine/goal/goal_models.dart';
import 'package:dodroide/engine/goal/session_report.dart';
import 'package:dodroide/engine/index/codebase_indexer.dart';
import 'package:dodroide/engine/router/cost_guardrail.dart';
import 'package:dodroide/engine/security/guard_service.dart';
import 'package:dodroide/engine/voice/voice_planner_service.dart';

void main() {
  group('P1 · BatteryPolicy', () {
    test('thermal SEVERE throttles, CRITICAL pauses, 5-min cool auto-resumes', () {
      final ev = BatteryPolicyEvaluator();
      final t0 = DateTime(2026, 12, 27, 18, 0);

      final severe = ev.evaluate(
        isRunning: true,
        isPausedForPower: false,
        isPausedForThermal: false,
        batteryPct: 80,
        isCharging: false,
        isBatterySaver: false,
        thermalStatus: DeviceThermalStatus.severe,
        now: t0,
      );
      expect(severe.throttleToOneWorker, isTrue);
      expect(severe.shouldPause, isFalse);

      final critical = ev.evaluate(
        isRunning: true,
        isPausedForPower: false,
        isPausedForThermal: false,
        batteryPct: 80,
        isCharging: false,
        isBatterySaver: false,
        thermalStatus: DeviceThermalStatus.critical,
        now: t0,
      );
      expect(critical.shouldPause, isTrue);

      final cool1 = ev.evaluate(
        isRunning: false,
        isPausedForPower: false,
        isPausedForThermal: true,
        batteryPct: 80,
        isCharging: false,
        isBatterySaver: false,
        thermalStatus: DeviceThermalStatus.light,
        now: t0.add(const Duration(minutes: 1)),
      );
      expect(cool1.shouldResume, isFalse);

      final cool5 = ev.evaluate(
        isRunning: false,
        isPausedForPower: false,
        isPausedForThermal: true,
        batteryPct: 80,
        isCharging: false,
        isBatterySaver: false,
        thermalStatus: DeviceThermalStatus.none,
        now: t0.add(const Duration(minutes: 6)),
      );
      expect(cool5.shouldResume, isTrue);
    });

    test('low battery pauses unplugged and resumes on charge; wakelock logs', () {
      final ev = BatteryPolicyEvaluator();
      final low = ev.evaluate(
        isRunning: true,
        isPausedForPower: false,
        isPausedForThermal: false,
        batteryPct: 12,
        isCharging: false,
        isBatterySaver: false,
        thermalStatus: DeviceThermalStatus.none,
      );
      expect(low.shouldPause, isTrue);

      final charge = ev.evaluate(
        isRunning: false,
        isPausedForPower: true,
        isPausedForThermal: false,
        batteryPct: 14,
        isCharging: true,
        isBatterySaver: false,
        thermalStatus: DeviceThermalStatus.none,
      );
      expect(charge.shouldResume, isTrue);

      final tel = const PowerTelemetry()
          .recordWakeLock(acquired: true, reason: 'model_call')
          .recordWakeLock(acquired: false, reason: 'done', deltaHeldMs: 60000);
      expect(tel.wakeLockMinutes, 1.0);
      expect(tel.wakeLockLog.first, contains('wakelock: acquire'));
    });
  });

  group('P2 · GuardService', () {
    test('flags dangerous amber, destructive typed DELETE, blocks allowlist on destructive', () {
      final gs = GuardService();
      final branch = gs.evaluate(
        command: 'git branch -D feature',
        origin: GuardOrigin.terminalBridge,
      );
      expect(branch.level, GuardLevel.dangerous);
      expect(branch.requiresTypedConfirmation, isFalse);
      expect(gs.allowExactForSession('git branch -D feature', branch.level), isTrue);

      final rmOutside = gs.evaluate(
        command: 'rm -rf ~/test',
        origin: GuardOrigin.phoneTerminal,
        voiceTranscript: 'delete my test folder',
      );
      expect(rmOutside.level, GuardLevel.destructive);
      expect(rmOutside.requiresTypedConfirmation, isTrue);
      expect(rmOutside.voiceTranscript, 'delete my test folder');
      expect(gs.allowExactForSession('rm -rf ~/test', rmOutside.level), isFalse);
      expect(GuardService.isValidTypedConfirmation('delete'), isFalse);
      expect(GuardService.isValidTypedConfirmation('DELETE'), isTrue);
    });
  });

  group('P3 · DiffGate', () {
    test('gates interactive always, Autopilot >200 lines & deletions, safe timeout only', () {
      const ev = DiffGateEvaluator(
        config: DiffGateConfig(
          autopilotLineThreshold: 200,
          autoApplyTimeoutMinutes: 5,
        ),
      );
      expect(ev.evaluate(isAutopilot: false, changedLines: 5).shouldGate, isTrue);
      expect(ev.evaluate(isAutopilot: true, changedLines: 40).shouldGate, isFalse);
      expect(ev.evaluate(isAutopilot: true, changedLines: 250).shouldGate, isTrue);
      expect(ev.evaluate(isAutopilot: true, changedLines: 1, isDeletion: true).isTier2, isTrue);

      final small = DiffGateRequest(
        id: 'dg1',
        taskId: 'T1',
        filePath: 'a.dart',
        unifiedDiff: '+hi',
        addedLines: 1,
        removedLines: 0,
        whyNote: 'fix',
        riskScore: 10,
        createdAt: DateTime.now(),
      );
      expect(ev.canAutoApplyOnTimeout(small), isTrue);
      final big = DiffGateRequest(
        id: 'dg2',
        taskId: 'T2',
        filePath: 'b.dart',
        unifiedDiff: '+hi',
        addedLines: 250,
        removedLines: 0,
        whyNote: 'refactor',
        riskScore: 40,
        createdAt: DateTime.now(),
      );
      expect(ev.canAutoApplyOnTimeout(big), isFalse);
      expect(
        DiffGateEvaluator.buildRejectionDirective(small, userNote: 'keep simple'),
        contains('DIFF REJECTED (a.dart'),
      );
    });
  });

  group('P4 · CostGuardrail', () {
    test('warns at 80%, pauses at cap, and blocks escalation when short', () {
      final cg = CostGuardrail(
        config: const CostGuardrailConfig(
          perGoalCapUsd: 0.10,
          dailyCapUsd: 2.00,
          priceTable: {
            'paid-strong': ModelPriceEntry(
              modelId: 'paid-strong',
              inputPerMillionUsd: 10.0,
              outputPerMillionUsd: 30.0,
            ),
            ...CostGuardrailConfig.defaultPriceTable,
          },
        ),
      );
      final warn = cg.evaluate(goalSpendUsd: 0.08, dailySpendUsd: 0.08, allFreePool: false);
      expect(warn.isWarning, isTrue);
      expect(warn.shouldPause, isFalse);

      final exceeded = cg.evaluate(goalSpendUsd: 0.10, dailySpendUsd: 0.10, allFreePool: false);
      expect(exceeded.shouldPause, isTrue);

      expect(
        cg.canAffordEscalation(
          currentGoalSpendUsd: 0.09,
          targetModelId: 'paid-strong',
          targetProviderId: 'cloud',
        ),
        isFalse,
      );
      expect(
        cg.evaluate(goalSpendUsd: 0.0, dailySpendUsd: 0.0, allFreePool: true).displayCostLabel,
        r'$0.00 — free pool',
      );
    });
  });

  group('P5 · VoicePlannerService', () {
    test('handles missing key, 429 quota fallback, and PLAN_READY marker', () async {
      final missing = await VoicePlannerService().sendAudioTurn(
        apiKey: '',
        audioBase64: 'AAA=',
      );
      expect(missing.missingKey, isTrue);

      final mock429 = MockClient((_) async => http.Response('rate limited', 429));
      final quota = await VoicePlannerService(client: mock429).sendAudioTurn(
        apiKey: 'key',
        audioBase64: 'AAA=',
      );
      expect(quota.shouldOfferOfflineFallback, isTrue);

      final mockOk = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': 'Dark mode ready for all screens. PLAN_READY'},
                  ],
                },
              },
            ],
          }),
          200,
        ),
      );
      final ok = await VoicePlannerService(client: mockOk).sendAudioTurn(
        apiKey: 'key',
        audioBase64: 'AAA=',
      );
      expect(ok.ok, isTrue);
      expect(ok.isPlanReady, isTrue);
      expect(ok.replyText.contains('PLAN_READY'), isFalse);
    });
  });

  group('P6 · CodebaseIndex', () {
    test('chunks symbols, runs BM25 retrieval, feeds Curator handoff packet', () async {
      final dir = await Directory.systemTemp.createTemp('dodroide_idx_');
      try {
        await File(p.join(dir.path, 'auth_service.dart')).writeAsString(
          'class AuthService {\n  void login() {}\n}\nclass TokenManager {\n  void refresh() {}\n}\n',
        );
        await File(p.join(dir.path, 'theme.dart')).writeAsString(
          'class DarkTheme {\n  final int bg = 0;\n}\n',
        );
        final indexer = CodebaseIndexer(projectRootPath: dir.path);
        final stats = await indexer.rebuildIndex();
        expect(stats.filesIndexed, 2);
        expect(stats.chunkCount, greaterThanOrEqualTo(2));

        final hits = indexer.retrieve('AuthService login', topK: 3);
        expect(hits.first.filePath, contains('auth_service.dart'));
        expect(indexer.buildProjectMap(), contains('AuthService'));

        final packet = const Curator().buildHandoffPacket(
          goal: GoalRecord(
            id: 'g1',
            goal: 'Fix login',
            status: GoalStatus.running,
            baseBranch: 'main',
            createdAt: DateTime.now(),
          ),
          task: const GoalTask(
            id: 'T1',
            title: 'Fix login',
            detail: 'Update AuthService',
            acceptance: ['Tests pass'],
          ),
          journalContent: '',
          retrievedChunks: [for (final h in hits) '${h.citation}\n${h.content}'],
        );
        expect(packet, contains('Relevant Codebase Index Chunks'));
        expect(packet, contains('auth_service.dart'));
        indexer.dispose();
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });

  group('P7 · SessionReport', () {
    test('generates secret-scanned Markdown and PR format', () {
      final goal = GoalRecord(
        id: 'goal_test_rep',
        goal: 'Add dark mode',
        status: GoalStatus.done,
        baseBranch: 'main',
        createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
        completedAt: DateTime.now(),
        tokenUsed: 12000,
        tokensByTier: const {'strong': 4000, 'cheap': 8000},
        filesChanged: const ['lib/theme.dart'],
        plan: const [
          GoalTask(
            id: 'T1',
            title: 'Theme tokens',
            detail: 'Add colors',
            acceptance: ['Compiles'],
            status: GoalTaskStatus.done,
            workerSummary: 'Used key sk-1234567890abcdefghij',
          ),
        ],
      );
      final gen = SessionReportGenerator();
      final res = gen.buildMarkdown(goal, estimatedCostUsd: 0.0);
      expect(res.redactedCount, greaterThan(0));
      expect(res.markdown.contains('sk-1234567890abcdefghij'), isFalse);
      expect(res.markdown, contains('SecretGuard scan:'));

      final pr = gen.buildPrDescription(goal);
      expect(pr, contains('### Summary'));
      expect(pr, contains('### Changes'));
      expect(pr, contains('### Test plan'));
    });
  });
}
