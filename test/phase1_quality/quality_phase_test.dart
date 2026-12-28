import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/context_compactor.dart';
import 'package:dodroide/engine/notifications/notification_policy.dart';
import 'package:dodroide/engine/quality/quality_loop.dart';
import 'package:dodroide/engine/quality/worker_watchdog.dart';
import 'package:dodroide/features/goal/quality_loop_card.dart';
import 'package:dodroide/features/settings/diagnostics_screen.dart';
import 'package:dodroide/features/settings/notification_settings_screen.dart';

void main() {
  test('QualityLoop parses & dedupes structured errors and respects maxFixRounds', () async {
    var calls = 0;
    final loop = QualityLoop(
      config: const QualityConfig(lintCmd: 'flutter analyze', maxFixRounds: 2),
      runner: (_, __) async {
        calls++;
        return (
          exitCode: 1,
          output: 'lib/a.dart:10: Undefined name foo\nlib/a.dart:10: Undefined name foo\nlib/b.dart:4: Missing semicolon',
        );
      },
    );
    final res = await loop.runChecks(round: 1);
    expect(calls, 1);
    expect(res.passed, isFalse);
    expect(res.errors.length, 2);
    expect(
      loop.evaluateStatus(result: res, userAcceptedRed: false),
      QualityLoopStatus.failedCanRetry,
    );
    expect(
      loop.evaluateStatus(result: res, userAcceptedRed: true),
      QualityLoopStatus.acceptedRed,
    );
  });

  test('WorkerWatchdog detects hangs, preserves in-flight writes, blocks on 3rd hang', () {
    var now = DateTime(2026, 12, 28, 12, 0);
    final wd = WorkerWatchdog(clock: () => now);
    wd.recordHeartbeat(
      'W1',
      taskId: 'T1',
      activeTool: 'run_command',
      toolStarting: true,
      inFlightFileWrite: true,
    );
    now = now.add(const Duration(minutes: 6));
    final hangs = wd.checkHangs();
    expect(hangs.length, 1);
    expect(hangs.first.waitForFileWrite, isTrue);
    expect(hangs.first.snapshot.blockedAfterExhaustion, isFalse);

    wd.forceHangForTest(workerId: 'W1', taskId: 'T1');
    final third = wd.forceHangForTest(workerId: 'W1', taskId: 'T1');
    expect(third.blockedAfterExhaustion, isTrue);
  });

  test('Auto-Compaction triggers at 80% and hard-pauses at 95%', () {
    const c = ContextCompactor();
    expect(
      c.evaluateActualUsage(actualTokensUsed: 70000, modelContextLimit: 100000),
      AutoCompactAction.none,
    );
    expect(
      c.evaluateActualUsage(actualTokensUsed: 80000, modelContextLimit: 100000),
      AutoCompactAction.compactNow,
    );
    expect(
      c.evaluateActualUsage(actualTokensUsed: 95000, modelContextLimit: 100000),
      AutoCompactAction.pauseCompactResume,
    );
  });

  test('NotificationPolicy enforces quiet hours except Approvals and Done', () {
    const p = NotificationPolicyConfig(quietHoursEnabled: true);
    final night = DateTime(2026, 12, 28, 1, 30);
    expect(p.isInQuietHours(night), isTrue);
    expect(p.shouldDeliver(NotificationKind.goalProgress, at: night), isFalse);
    expect(p.shouldDeliver(NotificationKind.voice, at: night), isFalse);
    expect(p.shouldDeliver(NotificationKind.approvals, at: night), isTrue);
    expect(p.shouldDeliver(NotificationKind.done, at: night), isTrue);
  });

  testWidgets('Phase 1 UI cards render cleanly at 375x812', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: CadenceTheme.dark(),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              QualityLoopCard(
                result: const QualityRunResult(
                  passed: false,
                  errors: [QualityError(file: 'a.dart', line: 1, message: 'err')],
                  rawOutput: 'err',
                  round: 2,
                ),
                maxRounds: 2,
                onKeepFixing: () {},
                onAcceptWithWarnings: () {},
                onRollback: () {},
              ),
              const SizedBox(height: 220, child: DiagnosticsScreen()),
              const SizedBox(height: 260, child: NotificationSettingsScreen()),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Keep fixing'), findsOneWidget);
    expect(find.text('Diagnostics'), findsOneWidget);
    expect(find.text('Notifications'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
