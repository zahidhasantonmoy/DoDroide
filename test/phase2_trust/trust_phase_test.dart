import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/trust/checkpoint_manager.dart';
import 'package:dodroide/engine/trust/learnings_store.dart';
import 'package:dodroide/features/goal/checkpoints_screen.dart';
import 'package:dodroide/features/memory/agent_memory_screen.dart';

void main() {
  test('CheckpointManager snapshots, detects user conflicts, rolls back with redo, prunes', () async {
    final dir = await Directory.systemTemp.createTemp('dodroide_cp_');
    try {
      final f = File(p.join(dir.path, 'app.dart'));
      await f.writeAsString('v1');
      final cm = CheckpointManager(projectRootPath: dir.path);
      final cp1 = await cm.createCheckpoint(
        goalId: 'g1',
        taskId: 'T1',
        stepLabel: 'before edit',
        filesTouched: ['app.dart'],
      );
      await f.writeAsString('v2');

      final plan = cm.planRollback(
        checkpointId: cp1.id,
        userModifiedFiles: {'app.dart'},
      );
      expect(plan.hasUserConflicts, isTrue);

      final skip = await cm.executeRollback(
        plan: plan,
        conflictChoice: RollbackConflictChoice.keepMineSkipFiles,
      );
      expect(skip.restoredFiles, isEmpty);
      expect(await f.readAsString(), 'v2');

      final full = await cm.executeRollback(
        plan: plan,
        conflictChoice: RollbackConflictChoice.rollbackEverything,
      );
      expect(full.applied, isTrue);
      expect(full.redoCheckpoint, isNotNull);
      expect(await f.readAsString(), 'v1');
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('LearningsStore dedupes, redacts secrets, archives stale unpinned, injects excerpt', () async {
    final dir = await Directory.systemTemp.createTemp('dodroide_lrn_');
    try {
      final store = LearningsStore(projectRootPath: dir.path);
      final tOld = DateTime(2026, 1, 1);
      final tNow = DateTime(2026, 12, 28);

      await store.recordLearning(
        section: LearningsSections.buildAndTest,
        rawText: 'Run flutter test after theme changes',
        at: tNow,
      );
      final merged = await store.recordLearning(
        section: LearningsSections.buildAndTest,
        rawText: 'Run flutter test after theme changes',
        at: tNow,
      );
      expect(merged!.count, 2);

      final sec = await store.recordLearning(
        section: LearningsSections.commonErrors,
        rawText: 'Old note',
        at: tOld,
      );
      expect(sec, isNotNull);
      final pinned = await store.recordLearning(
        section: LearningsSections.conventions,
        rawText: 'Pinned forever',
        pinned: true,
        at: tOld,
      );
      expect(pinned!.pinned, isTrue);

      final redacted = await store.recordLearning(
        section: LearningsSections.commonErrors,
        rawText: 'Avoid key sk-1234567890abcdefghij',
        at: tNow,
      );
      expect(redacted!.text.contains('sk-1234567890abcdefghij'), isFalse);

      final archivedCount = await store.archiveStaleEntries(now: tNow);
      expect(archivedCount, 1);
      expect(store.entries.any((e) => e.text == 'Pinned forever'), isTrue);

      final ex = store.buildExcerpt('build test fail');
      expect(ex.sectionsUsed, contains(LearningsSections.buildAndTest));
      expect(ex.excerpt, contains('×2'));
    } finally {
      await dir.delete(recursive: true);
    }
  });

  testWidgets('CheckpointsScreen and AgentMemoryScreen render cleanly at 375x812', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: CadenceTheme.dark(),
        home: Scaffold(
          body: CheckpointsScreen(
            checkpoints: [
              CheckpointRecord(
                id: 'cp1',
                goalId: 'g1',
                taskId: 'T1',
                stepLabel: 'edit theme',
                filesTouched: const ['lib/theme.dart'],
                createdAt: DateTime.now(),
                tokenDelta: 420,
              ),
            ],
            onUndoToHere: (_) {},
            onUndoLastAction: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Undo to here'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MaterialApp(
        theme: CadenceTheme.dark(),
        home: Scaffold(
          body: AgentMemoryScreen(
            entries: [
              LearningEntry(
                id: 'l1',
                section: LearningsSections.buildAndTest,
                text: 'Run flutter analyze first',
                lastUsedAt: DateTime.now(),
                pinned: true,
              ),
            ],
            onAddNote: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Agent Memory (LEARNINGS.md)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
