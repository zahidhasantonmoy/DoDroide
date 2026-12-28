import 'package:flutter_test/flutter_test.dart';
import 'package:dodroide/engine/editor/file_version_tracker.dart';
import 'package:dodroide/engine/goal/diff_gate.dart';

void main() {
  test('FileVersionTracker rejects stale base_version with SaveConflictException', () {
    final tracker = FileVersionTracker();
    final v1 = tracker.recordRead('lib/theme.dart', 'a\nb\nc', device: 'phone');

    // PC saves first -> advances version.
    final v2 = tracker.commitSave(
      path: 'lib/theme.dart',
      content: 'a\nb-pc\nc',
      writerDevice: 'PC-Lenovo',
      baseVersionHash: v1.contentHash,
    );
    expect(v2.contentHash, isNot(v1.contentHash));

    // Stale save from phone using v1 throws SaveConflictException.
    expect(
      () => tracker.commitSave(
        path: 'lib/theme.dart',
        content: 'a\nb-phone\nc',
        writerDevice: 'phone',
        baseVersionHash: v1.contentHash,
      ),
      throwsA(isA<SaveConflictException>()),
    );
  });

  test('threeWayMerge auto-merges non-overlapping hunks and flags overlaps', () {
    final clean = FileVersionTracker.threeWayMerge(
      base: 'line1\nline2\nline3',
      ours: 'line1-ours\nline2\nline3',
      theirs: 'line1\nline2\nline3-theirs',
    );
    expect(clean.isClean, isTrue);
    expect(clean.autoMergedCount, 2);
    expect(clean.mergedText, 'line1-ours\nline2\nline3-theirs');

    final conflict = FileVersionTracker.threeWayMerge(
      base: 'line1\nline2',
      ours: 'line1\nours2',
      theirs: 'line1\ntheirs2',
    );
    expect(conflict.isClean, isFalse);
    expect(conflict.conflictCount, 1);
    expect(conflict.mergedText, contains('<<<<<<< YOURS'));
  });

  test('advisory edit lock expires after TTL', () {
    final tracker = FileVersionTracker(lockTtl: const Duration(seconds: 60));
    tracker.touchAdvisoryLock('lib/main.dart', 'PC-Lenovo');
    expect(tracker.activeLockFor('lib/main.dart')?.device, 'PC-Lenovo');
    expect(tracker.hasUnsavedBuffer('lib/main.dart'), isTrue);

    final later = DateTime.now().add(const Duration(seconds: 65));
    expect(tracker.activeLockFor('lib/main.dart', now: later), isNull);
  });

  test('DiffGate refuses to silently clobber unsaved user buffer', () {
    const evaluator = DiffGateEvaluator();
    final decision = evaluator.evaluate(
      isAutopilot: true,
      changedLines: 5,
      hasUnsavedUserBuffer: true,
    );
    expect(decision.shouldGate, isTrue);
    expect(decision.reason, contains('unsaved changes'));
  });
}
