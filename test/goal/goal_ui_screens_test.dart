import 'package:dodroide/core/i18n/app_localizations.dart';
import 'package:dodroide/core/theme/cadence_colors.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/goal/goal_models.dart';
import 'package:dodroide/features/goal/autopilot_limits_screen.dart';
import 'package:dodroide/features/goal/goal_activity_screen.dart';
import 'package:dodroide/features/goal/goal_approvals_screen.dart';
import 'package:dodroide/features/goal/goal_chat_cards.dart';
import 'package:dodroide/features/goal/goal_controller.dart';
import 'package:dodroide/features/goal/goal_log_viewer_screen.dart';
import 'package:dodroide/features/goal/goal_summary_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeGoalController extends GoalController {
  @override
  GoalState build() {
    final g = GoalRecord(
      id: 'goal_ui_1',
      goal: 'Add dark mode and make all tests pass',
      status: GoalStatus.running,
      baseBranch: 'main',
      createdAt: DateTime.now().subtract(const Duration(minutes: 4)),
      plan: const [
        GoalTask(id: 'T1', title: 'Palette tokens', status: GoalTaskStatus.done),
        GoalTask(
          id: 'T2',
          title: 'Theme wiring',
          status: GoalTaskStatus.inProgress,
          assignedWorker: 'W1',
        ),
      ],
      queues: GoalQueues(
        ready: const ['T3'],
        approval: [
          GoalApprovalItem(
            id: 'a1',
            taskId: 'T2',
            actionKind: 'run_command',
            commandOrPath: './gradlew test',
            tier: ApprovalTier.tier1Allowlisted,
            riskScore: 35,
            reason: 'Tier-1 command',
            requestedBy: 'W1',
            createdAt: DateTime.now(),
          ),
          GoalApprovalItem(
            id: 'a2',
            taskId: 'T2',
            actionKind: 'run_command',
            commandOrPath: 'rm -rf ~/test',
            tier: ApprovalTier.tier2HardStop,
            riskScore: 92,
            reason: 'Hard stop',
            requestedBy: 'W1',
            createdAt: DateTime.now(),
          ),
        ],
      ),
    );
    return GoalState(activeGoal: g, goals: [g]);
  }
}

Widget _wrap(Widget child, {Locale locale = const Locale('en')}) {
  return ProviderScope(
    overrides: [goalControllerProvider.overrideWith(_FakeGoalController.new)],
    child: MaterialApp(
      theme: CadenceTheme.dark(),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  test('modeGoal violet tokens match Stitch design system', () {
    expect(CadenceColors.dark.modeGoal, const Color(0xFF7C3AED));
    expect(CadenceColors.dark.modeGoalContainer, const Color(0xFF2E1065));
    expect(CadenceColors.dark.onModeGoalContainer, const Color(0xFFDDD6FE));
  });

  testWidgets('GoalChatCard, SupervisorBubble, VerifierVerdictCard render on 375px', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final g = GoalRecord(
      id: 'goal_ui_1',
      goal: 'Add dark mode',
      status: GoalStatus.running,
      baseBranch: 'main',
      createdAt: DateTime.now(),
      plan: const [
        GoalTask(id: 'T1', title: 'Tokens', status: GoalTaskStatus.done),
      ],
    );

    await tester.pumpWidget(
      _wrap(
        ListView(
          padding: const EdgeInsets.all(12),
          children: [
            GoalChatCard(goal: g),
            const SupervisorBubble(
              decisionLabel: 'next_task',
              directive: 'Move to T2',
            ),
            const VerifierVerdictCard(
              taskId: 'T1',
              verdict: GoalVerdict(
                pass: true,
                items: [
                  VerdictItem(
                    criterion: 'tests pass',
                    pass: true,
                    evidence: '18/18 green',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1/1'), findsOneWidget);
    expect(find.text('Supervisor'), findsOneWidget);
    expect(find.textContaining('Verifier'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Activity, Approvals, Summary, Autopilot Limits & Log Viewer render cleanly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    for (final screen in const <Widget>[
      GoalActivityScreen(goalId: 'goal_ui_1'),
      GoalApprovalsScreen(goalId: 'goal_ui_1'),
      GoalSummaryScreen(goalId: 'goal_ui_1'),
      AutopilotLimitsScreen(),
      GoalLogViewerScreen(goalId: 'goal_ui_1'),
    ]) {
      await tester.pumpWidget(_wrap(screen));
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or error in ${screen.runtimeType}',
      );
    }
  });
}
