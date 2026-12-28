import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/goal/goal_models.dart';
import 'package:dodroide/engine/goal/goal_store.dart';
import 'package:dodroide/engine/goal/step_journal.dart';
import 'package:dodroide/engine/trust/checkpoint_manager.dart';
import 'package:dodroide/engine/update/update_guard_service.dart';
import 'package:dodroide/features/goal/resume_banner.dart';
import 'package:dodroide/features/settings/oem_guide_screen.dart';

void main() {
  test('StepJournal kill -9 simulation detects process death and rolls back partial write', () async {
    final tmp = await Directory.systemTemp.createTemp('dd_p1_wal_');
    try {
      final target = File('${tmp.path}/lib/theme.dart');
      await target.parent.create(recursive: true);
      await target.writeAsString('final original = true;\n');

      final store = GoalStore(projectRootPath: tmp.path);
      final cp = CheckpointManager(projectRootPath: tmp.path);
      final journal = StepJournal(projectRootPath: tmp.path);

      final goal = GoalRecord(
        id: 'goal_test_kill',
        goal: 'Update theme',
        status: GoalStatus.running,
        baseBranch: 'main',
        createdAt: DateTime.now(),
      );
      await store.save(goal);

      // Simulate kill -9 mid-write with corrupt content.
      await journal.simulateProcessDeathMidToolCall(
        goalId: goal.id,
        taskId: 'T3',
        relativePath: 'lib/theme.dart',
        intendedContent: 'final updated = true;\n',
        partialCorruptContent: 'final upd<<<TRUNCATED',
        checkpointManager: cp,
      );

      // Simulate fresh process relaunch (new CheckpointManager instance).
      final freshCp = CheckpointManager(projectRootPath: tmp.path);
      Map<String, dynamic>? forensic;
      final report = await journal.analyzeAndRecover(
        goal: goal,
        checkpointManager: freshCp,
        onForensicLog: (ev) => forensic = ev,
      );

      expect(report.detectedProcessDeath, isTrue);
      expect(report.needsResumeBanner, isTrue);
      expect(report.inFlightTaskId, 'T3');
      expect(report.inFlightStepCount, greaterThanOrEqualTo(1));
      expect(report.rolledBackFiles, contains('lib/theme.dart'));
      expect(await target.readAsString(), 'final original = true;\n');
      expect(forensic?['event'], 'process_death');
    } finally {
      await tmp.delete(recursive: true);
    }
  });

  test('GoalStore fsync atomic save survives reload with queues intact', () async {
    final tmp = await Directory.systemTemp.createTemp('dd_p1_store_');
    try {
      final store = GoalStore(projectRootPath: tmp.path);
      final g = GoalRecord(
        id: 'goal_atomic',
        goal: 'Durable queue check',
        status: GoalStatus.running,
        baseBranch: 'main',
        createdAt: DateTime.now(),
        queues: const GoalQueues(ready: ['T1', 'T2']),
      );
      await store.save(g);
      final loaded = await store.load('goal_atomic');
      expect(loaded, isNotNull);
      expect(loaded!.queues.ready, ['T1', 'T2']);
    } finally {
      await tmp.delete(recursive: true);
    }
  });

  test('UpdateGuardService defers update until step boundary (never mid-tool-call)', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    var applied = false;
    final guard = container.read(updateGuardProvider.notifier);
    guard.configure(onApply: () async => applied = true);

    await guard.offerUpdate(
      const AvailableAppUpdate(version: '1.9.0', changelog: '· CI auto-fix'),
      isEngineOrGoalRunning: true,
      activeTaskLabel: 'T3 4/7',
    );
    expect(container.read(updateGuardProvider).showModal, isTrue);
    expect(applied, isFalse);

    guard.requestSafeUpdateAtBoundary();
    expect(container.read(updateGuardProvider).deferredUntilStepBoundary, isTrue);

    // Must NOT apply mid-tool-call.
    final midRes = await guard.consumeBoundaryIfReady(isMidToolCall: true);
    expect(midRes, isFalse);
    expect(applied, isFalse);

    // Must apply at clean boundary after checkpoint/WAL flush.
    var flushed = false;
    final ok = await guard.consumeBoundaryIfReady(
      isMidToolCall: false,
      onSaveCheckpointAndFlushWal: () async => flushed = true,
    );
    expect(ok, isTrue);
    expect(flushed, isTrue);
    expect(applied, isTrue);
  });

  test('OEM guide maps manufacturers to tailored steps', () {
    expect(OemGuideScreen.stepsForManufacturer('Xiaomi').brandLabel, contains('Xiaomi'));
    expect(OemGuideScreen.stepsForManufacturer('samsung').brandLabel, contains('Samsung'));
    expect(OemGuideScreen.stepsForManufacturer('HUAWEI').brandLabel, contains('Huawei'));
    expect(OemGuideScreen.stepsForManufacturer('Google').brandLabel, contains('Pixel'));
  });

  testWidgets('GoalResumeBanner renders headline and actions', (tester) async {
    const report = RecoveryReport(
      goalId: 'g1',
      detectedProcessDeath: true,
      inFlightTaskId: 'T3',
      inFlightStepCount: 2,
      rolledBackFiles: ['lib/theme.dart'],
      journalTail: [],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: CadenceTheme.dark(),
        home: Scaffold(
          body: GoalResumeBanner(
            report: report,
            onResume: () {},
            onReviewJournal: () {},
            onDiscard: () {},
          ),
        ),
      ),
    );
    expect(find.textContaining('T3, 2 steps were in flight'), findsOneWidget);
    expect(find.text('Resume'), findsOneWidget);
    expect(find.text('Review journal'), findsOneWidget);
    expect(find.text('Discard run'), findsOneWidget);
  });
}
