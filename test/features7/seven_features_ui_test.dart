import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dodroide/core/i18n/app_localizations.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/goal/diff_gate.dart';
import 'package:dodroide/engine/router/cost_guardrail.dart';
import 'package:dodroide/engine/security/guard_service.dart';
import 'package:dodroide/features/goal/diff_gate_card.dart';
import 'package:dodroide/features/goal/guard_card.dart';
import 'package:dodroide/features/goal/spend_meter_widget.dart';
import 'package:dodroide/features/voice/voice_planner_screen.dart';

Widget _wrap(Widget child, Size size) => ProviderScope(
  child: MaterialApp(
    theme: CadenceTheme.dark(),
    locale: const Locale('en'),
    supportedLocales: const [Locale('en'), Locale('bn')],
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: Scaffold(
      body: SizedBox(width: size.width, height: size.height, child: child),
    ),
  ),
);

void main() {
  testWidgets('GuardConfirmationCard enforces typed DELETE for destructive commands', (
    tester,
  ) async {
    var approved = false;
    await tester.pumpWidget(
      _wrap(
        SingleChildScrollView(
          child: GuardConfirmationCard(
            evaluation: const GuardEvaluation(
              level: GuardLevel.destructive,
              command: 'rm -rf ~/test',
              origin: GuardOrigin.terminalBridge,
              ruleMatched: 'destructive_rm_outside_project',
              reason: 'Destructive hard stop',
              riskScore: 95,
              requiresTypedConfirmation: true,
            ),
            onApprove: () => approved = true,
            onDeny: () {},
          ),
        ),
        const Size(375, 812),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approve'));
    await tester.pump();
    expect(approved, isFalse);

    await tester.enterText(find.byType(TextField), 'DELETE');
    await tester.pump();
    await tester.tap(find.text('Approve'));
    await tester.pump();
    expect(approved, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DiffGateCard, SpendMeterWidget, and VoicePlannerScreen render cleanly at 375x812', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      _wrap(
        ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DiffGateCard(
              request: DiffGateRequest(
                id: 'dg1',
                taskId: 'T1',
                filePath: 'Theme.kt',
                unifiedDiff: '@@ -1,2 +1,2 @@\n-old\n+new',
                addedLines: 1,
                removedLines: 1,
                whyNote: 'Apply dark palette',
                riskScore: 35,
                createdAt: DateTime.now(),
              ),
              onApply: () {},
              onEditInEditor: () {},
              onReject: (_) {},
            ),
            const SpendMeterWidget(
              tokensUsed: 152000,
              tokenBudget: 400000,
              tokensByRole: {'worker': 120000, 'supervisor': 32000},
              costStatus: CostStatus(
                goalSpendUsd: 0.50,
                dailySpendUsd: 0.50,
                perGoalCapUsd: 0.50,
                dailyCapUsd: 2.00,
                isWarning: true,
                isGoalCapExceeded: true,
                isDailyCapExceeded: false,
                hasUnknownPrices: false,
                allFreePool: false,
              ),
            ),
          ],
        ),
        const Size(375, 812),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Reject — try another way'), findsOneWidget);
    expect(find.textContaining('Cost cap reached'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(_wrap(const VoicePlannerScreen(), const Size(375, 812)));
    await tester.pumpAndSettle();
    expect(find.text('Plan by voice'), findsOneWidget);
    expect(find.text('Start goal with this plan'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
