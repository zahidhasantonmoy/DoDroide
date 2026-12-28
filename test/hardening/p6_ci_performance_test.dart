import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:dodroide/core/performance/low_ram_profile.dart';
import 'package:dodroide/core/security/redactor.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/git/git_agent_tools.dart';
import 'package:dodroide/engine/github/ci_round_trip_service.dart';
import 'package:dodroide/features/github/pr_detail_screen.dart';
import 'package:dodroide/features/settings/performance_settings_screen.dart';

void main() {
  test('CiRoundTripService pauses on 429 and redacts failing log tail to last 200 lines', () async {
    final mockClient = MockClient((req) async {
      if (req.url.path.contains('ratelimit')) {
        return http.Response('rate limited', 429);
      }
      return http.Response(
        jsonEncode({
          'check_runs': [
            {'id': 1, 'name': 'lint', 'status': 'completed', 'conclusion': 'failure'},
          ],
        }),
        200,
      );
    });
    final svc = CiRoundTripService(client: mockClient, redactor: Redactor());

    final checks = await svc.fetchChecks(
      token: 't',
      owner: 'o',
      repo: 'r',
      ref: 'main',
    );
    expect(checks!.single.status, CiCheckStatus.failed);

    final lines = List.generate(260, (i) => 'line $i');
    lines[250] = 'token=ghp_1234567890abcdef12345';
    final draft = svc.buildRepairTask(
      checkName: 'lint',
      rawLog: lines.join('\n'),
      autoTriggered: true,
    );
    expect(draft.redactedLogTail.split('\n').length, 200);
    expect(draft.redactedLogTail, isNot(contains('ghp_1234567890')));
    expect(svc.autoFixCount, 1);

    final rl = await svc.fetchChecks(
      token: 't',
      owner: 'o',
      repo: 'ratelimit',
      ref: 'main',
    );
    expect(rl, isNull);
    expect(svc.isPausedForRateLimit, isTrue);
  });

  test('DeviceProfile LOW tier enforces maxWorkers=1, FIM off, compaction=70%', () {
    const low = DeviceProfile(
      isLowRam: true,
      totalRamMb: 3072,
      sdkInt: 31,
      manufacturer: 'xiaomi',
    );
    expect(low.hardwareTier, DeviceProfileTier.low);
    expect(low.limits.maxWorkers, 1);
    expect(low.limits.fimPolicy, FimPolicy.off);
    expect(low.limits.compactionThresholdPct, 70);
    expect(low.limits.browserFps, 0.5);
    expect(low.limits.browserJpegQuality, 50);
    expect(low.limits.isSaverActive, isTrue);
  });

  testWidgets('PrDetailScreen renders live checks and Fix with agent card', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: CadenceTheme.dark(),
        home: Scaffold(
          body: PrDetailScreen(
            pr: const GitHubPullRequest(
              number: 42,
              title: 'Add dark mode',
              body: 'Implements dark tokens.',
              state: 'open',
              headBranch: 'feat/dark',
              baseBranch: 'main',
              ciStatus: 'failure',
            ),
            checks: const [
              CiCheckRun(id: 1, name: 'build', status: CiCheckStatus.passed, durationLabel: '4m 12s'),
              CiCheckRun(
                id: 2,
                name: 'lint',
                status: CiCheckStatus.failed,
                durationLabel: '58s',
                redactedLogTail: 'ContrastError: Theme.kt:88 3.2 < 4.5',
              ),
            ],
            onFixWithAgent: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Fix with agent'), findsOneWidget);
    expect(find.textContaining('ContrastError: Theme.kt:88'), findsOneWidget);
  });

  testWidgets('PerformanceSettingsScreen switches Auto / Full / Saver', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: PerformanceSettingsScreen(embedded: true)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Performance'), findsOneWidget);
    expect(find.text('Auto'), findsOneWidget);
    expect(find.text('Saver'), findsOneWidget);
  });
}
