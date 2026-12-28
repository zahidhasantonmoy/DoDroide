import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

enum RollbackScope { lastAction, lastTask, entireGoal }

enum RollbackConflictChoice { keepMineSkipFiles, rollbackEverything, cancel }

@immutable
class CheckpointRecord {
  const CheckpointRecord({
    required this.id,
    required this.goalId,
    required this.taskId,
    required this.stepLabel,
    required this.filesTouched,
    required this.createdAt,
    this.tokenDelta = 0,
    this.fileSnapshots = const {},
    this.isRollbackPoint = false,
    this.isGitBacked = false,
  });

  final String id;
  final String goalId;
  final String taskId;
  final String stepLabel;
  final List<String> filesTouched;
  final DateTime createdAt;
  final int tokenDelta;
  final Map<String, String> fileSnapshots; // relPath -> pre-mutation content
  final bool isRollbackPoint;
  final bool isGitBacked;

  String get commitMessage =>
      'checkpoint: $taskId · $stepLabel · ${filesTouched.join(', ')}';

  int get estimatedBytes =>
      fileSnapshots.values.fold(0, (s, v) => s + v.length);

  Map<String, dynamic> toJson() => {
    'id': id,
    'goal_id': goalId,
    'task_id': taskId,
    'step_label': stepLabel,
    'files_touched': filesTouched,
    'created_at': createdAt.toIso8601String(),
    'token_delta': tokenDelta,
    'is_rollback_point': isRollbackPoint,
    'is_git_backed': isGitBacked,
  };
}

@immutable
class RollbackPlan {
  const RollbackPlan({
    required this.targetCheckpoint,
    required this.filesToRestore,
    required this.overlappingUserEdits,
  });

  final CheckpointRecord targetCheckpoint;
  final List<String> filesToRestore;
  final List<String> overlappingUserEdits;

  bool get hasUserConflicts => overlappingUserEdits.isNotEmpty;
}

/// Manages per-mutation **Checkpoints** & reversible **Rollback** (§5).
///
/// - Stores snapshots under `.dodroide/checkpoints/<goal_id>/` (non-git) and
///   tracks hidden branch metadata `dodroide/checkpoints/<goal_id>` (git).
/// - Every rollback creates its own checkpoint first (**Redo** supported).
/// - Detects overlapping uncommitted user edits before restoring.
/// - Retention pruner keeps all during active goal; after `done`: first + last
///   + 1/hour capped at `maxRetentionBytes` (200 MB).
class CheckpointManager {
  CheckpointManager({
    required this.projectRootPath,
    this.maxRetentionBytes = 200 * 1024 * 1024,
  });

  final String projectRootPath;
  final int maxRetentionBytes;
  final List<CheckpointRecord> _checkpoints = [];
  int _seq = 0;

  List<CheckpointRecord> get checkpoints => List.unmodifiable(_checkpoints);

  String hiddenBranchName(String goalId) => 'dodroide/checkpoints/$goalId';

  /// Captures a checkpoint BEFORE mutating [filesTouched].
  Future<CheckpointRecord> createCheckpoint({
    required String goalId,
    required String taskId,
    required String stepLabel,
    required List<String> filesTouched,
    int tokenDelta = 0,
    bool isRollbackPoint = false,
  }) async {
    _seq++;
    final snapshots = <String, String>{};
    for (final rel in filesTouched) {
      final f = File(p.join(projectRootPath, rel));
      if (await f.exists()) {
        snapshots[rel] = await f.readAsString();
      }
    }
    final rec = CheckpointRecord(
      id: 'cp_${DateTime.now().millisecondsSinceEpoch}_$_seq',
      goalId: goalId,
      taskId: taskId,
      stepLabel: stepLabel,
      filesTouched: filesTouched,
      createdAt: DateTime.now(),
      tokenDelta: tokenDelta,
      fileSnapshots: snapshots,
      isRollbackPoint: isRollbackPoint,
    );
    _checkpoints.add(rec);
    await _persistSnapshot(rec);
    await _persistIndex(goalId);
    return rec;
  }

  /// Loads persisted checkpoints and their pre-mutation file snapshots from disk.
  Future<void> loadFromDisk(String goalId) async {
    final dir = Directory(
      p.join(projectRootPath, '.dodroide', 'checkpoints', goalId),
    );
    final indexFile = File(p.join(dir.path, 'index.json'));
    if (!await indexFile.exists()) return;
    try {
      final decoded = jsonDecode(await indexFile.readAsString()) as List<dynamic>;
      _checkpoints.removeWhere((c) => c.goalId == goalId);
      for (final item in decoded.whereType<Map>()) {
        final m = Map<String, dynamic>.from(item);
        final id = (m['id'] as String?) ?? '';
        Map<String, String> snapshots = const {};
        final snapFile = File(p.join(dir.path, '$id.json'));
        if (await snapFile.exists()) {
          final snapRaw =
              jsonDecode(await snapFile.readAsString()) as Map<String, dynamic>;
          snapshots = snapRaw.map((k, v) => MapEntry(k, v.toString()));
        }
        _checkpoints.add(
          CheckpointRecord(
            id: id,
            goalId: (m['goal_id'] as String?) ?? goalId,
            taskId: (m['task_id'] as String?) ?? '',
            stepLabel: (m['step_label'] as String?) ?? '',
            filesTouched:
                (m['files_touched'] as List?)?.map((e) => e.toString()).toList() ??
                const [],
            createdAt:
                DateTime.tryParse((m['created_at'] as String?) ?? '') ??
                DateTime.now(),
            tokenDelta: (m['token_delta'] as num?)?.toInt() ?? 0,
            fileSnapshots: snapshots,
            isRollbackPoint: m['is_rollback_point'] == true,
            isGitBacked: m['is_git_backed'] == true,
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _persistSnapshot(CheckpointRecord rec) async {
    final dir = Directory(
      p.join(projectRootPath, '.dodroide', 'checkpoints', rec.goalId),
    );
    await dir.create(recursive: true);
    final snapFile = File(p.join(dir.path, '${rec.id}.json'));
    await snapFile.writeAsString(jsonEncode(rec.fileSnapshots), flush: true);
  }

  /// Prepares a rollback plan and detects any overlapping [userModifiedFiles].
  RollbackPlan planRollback({
    required String checkpointId,
    Set<String> userModifiedFiles = const {},
  }) {
    final target = _checkpoints.firstWhere(
      (c) => c.id == checkpointId,
      orElse: () => _checkpoints.last,
    );
    final files = target.fileSnapshots.keys.toList();
    final conflicts = files.where(userModifiedFiles.contains).toList();
    return RollbackPlan(
      targetCheckpoint: target,
      filesToRestore: files,
      overlappingUserEdits: conflicts,
    );
  }

  /// Executes rollback (always creating a Redo checkpoint first).
  Future<({bool applied, List<String> restoredFiles, CheckpointRecord? redoCheckpoint})>
  executeRollback({
    required RollbackPlan plan,
    RollbackConflictChoice conflictChoice =
        RollbackConflictChoice.rollbackEverything,
  }) async {
    if (conflictChoice == RollbackConflictChoice.cancel) {
      return (
        applied: false,
        restoredFiles: const <String>[],
        redoCheckpoint: null,
      );
    }

    final toRestore = conflictChoice == RollbackConflictChoice.keepMineSkipFiles
        ? plan.filesToRestore
              .where((f) => !plan.overlappingUserEdits.contains(f))
              .toList()
        : plan.filesToRestore;

    // Redo safety: checkpoint current state BEFORE rolling back.
    final redoCp = await createCheckpoint(
      goalId: plan.targetCheckpoint.goalId,
      taskId: plan.targetCheckpoint.taskId,
      stepLabel: 'pre-rollback (redo)',
      filesTouched: toRestore,
      isRollbackPoint: true,
    );

    for (final rel in toRestore) {
      final content = plan.targetCheckpoint.fileSnapshots[rel];
      if (content == null) continue;
      final f = File(p.join(projectRootPath, rel));
      await f.parent.create(recursive: true);
      await f.writeAsString(content);
    }

    return (
      applied: true,
      restoredFiles: toRestore,
      redoCheckpoint: redoCp,
    );
  }

  /// Retention after goal `done`: keep first + last + 1 per hour, cap 200 MB.
  int pruneAfterDone({String? goalId}) {
    final matching = goalId == null
        ? _checkpoints.toList()
        : _checkpoints.where((c) => c.goalId == goalId).toList();
    if (matching.length <= 2) return 0;

    final keepIds = <String>{matching.first.id, matching.last.id};
    final seenHours = <String>{};
    for (final cp in matching) {
      final hourKey =
          '${cp.createdAt.year}-${cp.createdAt.month}-${cp.createdAt.day}-${cp.createdAt.hour}';
      if (seenHours.add(hourKey)) {
        keepIds.add(cp.id);
      }
    }

    final before = _checkpoints.length;
    _checkpoints.removeWhere(
      (c) => (goalId == null || c.goalId == goalId) && !keepIds.contains(c.id),
    );

    // Enforce total size cap (drop oldest non-first/last if still over).
    var totalBytes = _checkpoints.fold<int>(0, (s, c) => s + c.estimatedBytes);
    while (totalBytes > maxRetentionBytes && _checkpoints.length > 2) {
      final dropped = _checkpoints.removeAt(1);
      totalBytes -= dropped.estimatedBytes;
    }

    return before - _checkpoints.length;
  }

  Future<void> _persistIndex(String goalId) async {
    final dir = Directory(
      p.join(projectRootPath, '.dodroide', 'checkpoints', goalId),
    );
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, 'index.json'));
    final jsonList = _checkpoints
        .where((c) => c.goalId == goalId)
        .map((c) => c.toJson())
        .toList();
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(jsonList));
  }
}
