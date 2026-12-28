import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/git/git_agent_tools.dart';
import 'package:dodroide/engine/goal/goal_models.dart';
import 'package:dodroide/engine/security/guard_service.dart';
import 'package:dodroide/features/github/pr_detail_screen.dart';

void main() {
  test('GitAgentTools enforces GuardService tiers on git_push and sanitizes PR body', () async {
    final mock = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'device_code': 'dc123',
          'user_code': 'ABCD-1234',
          'verification_uri': 'https://github.com/login/device',
          'interval': 5,
        }),
        200,
      ),
    );
    final tools = GitAgentTools(httpClient: mock);

    final mainPush = tools.evaluatePush(branch: 'main');
    expect(mainPush.level, GuardLevel.destructive);
    expect(mainPush.requiresTypedConfirmation, isTrue);

    final forcePush = tools.evaluatePush(branch: 'goal/t1', force: true);
    expect(forcePush.level, GuardLevel.destructive);

    final goalPushAuto = tools.evaluatePush(
      branch: 'goal/g1/w1',
      origin: GuardOrigin.autopilot,
      unattended: const UnattendedConfig(
        enabled: true,
        allowlist: ['git push origin goal/*'],
      ),
    );
    expect(goalPushAuto.autoApproved, isTrue);

    final sanitized = tools.sanitizePrBody('Token sk-1234567890abcdefghij');
    expect(sanitized.redactedCount, 1);
    expect(sanitized.sanitizedBody.contains('sk-1234567890abcdefghij'), isFalse);

    final code = await tools.startDeviceFlow(clientId: 'demo-id');
    expect(code.userCode, 'ABCD-1234');
    tools.dispose();
  });

  testWidgets('PrDetailScreen renders cleanly at 375x812', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: CadenceTheme.dark(),
        home: Scaffold(
          body: PrDetailScreen(
            pr: const GitHubPullRequest(
              number: 42,
              title: 'Add dark mode theme',
              body: '### Summary\nDark mode across all screens.',
              state: 'open',
              headBranch: 'goal/dark-mode',
              baseBranch: 'main',
              ciStatus: 'success',
              filesChanged: 6,
              additions: 140,
              deletions: 28,
              commentsCount: 2,
            ),
            onMerge: () {},
            onOpenDiff: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add dark mode theme'), findsOneWidget);
    expect(find.text('Merge PR'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
