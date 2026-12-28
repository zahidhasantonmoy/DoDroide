import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../trust/checkpoint_manager.dart';
import 'goal_models.dart';

enum WalEventKind {
  stepStart,
  stepEnd,
  toolStart,
  toolEnd,
  modelStart,
  modelEnd,
  stateTransition,
  intendedWrite,
  writeCompleted,
  pauseNetwork,
  pauseStorage,
  resume,
  processDeath,
  cleanShutdown,
}

@immutable
class WalEntry {
  const WalEntry({
    required this.seq,
    required this.ts,
    required this.kind,
    this.taskId,
    this.toolName,
    this.targetPath,
    this.contentHash,
    this.checkpointId,
    this.note,
  });

  final int seq;
  final DateTime ts;
  final WalEventKind kind;
  final String? taskId;
  final String? toolName;
  final String? targetPath;
  final String? contentHash;
  final String? checkpointId;
  final String? note;

  Map<String, dynamic> toJson() => {
    'seq': seq,
    'ts': ts.toIso8601String(),
    'kind': kind.name,
    if (taskId != null) 'taskId': taskId,
    if (toolName != null) 'toolName': toolName,
    if (targetPath != null) 'targetPath': targetPath,
    if (contentHash != null) 'contentHash': contentHash,
    if (checkpointId != null) 'checkpointId': checkpointId,
    if (note != null) 'note': note,
  };

  factory WalEntry.fromJson(Map<String, dynamic> json) => WalEntry(
    seq: (json['seq'] as num?)?.toInt() ?? 0,
    ts: DateTime.tryParse((json['ts'] as String?) ?? '') ?? DateTime.now(),
    kind: WalEventKind.values.firstWhere(
      (k) => k.name == json['kind'],
      orElse: () => WalEventKind.stateTransition,
    ),
    taskId: json['taskId'] as String?,
    toolName: json['toolName'] as String?,
    targetPath: json['targetPath'] as String?,
    contentHash: json['contentHash'] as String?,
    checkpointId: json['checkpointId'] as String?,
    note: json['note'] as String?,
  );
}

@immutable
class RecoveryReport {
  const RecoveryReport({
    required this.goalId,
    required this.detectedProcessDeath,
    required this.inFlightTaskId,
    required this.inFlightStepCount,
    required this.rolledBackFiles,
    required this.journalTail,
    this.forensicEvent,
  });

  final String goalId;
  final bool detectedProcessDeath;
  final String? inFlightTaskId;
  final int inFlightStepCount;
  final List<String> rolledBackFiles;
  final List<WalEntry> journalTail;
  final Map<String, dynamic>? forensicEvent;

  bool get needsResumeBanner =>
      detectedProcessDeath || inFlightStepCount > 0;

  String get bannerHeadline => inFlightTaskId != null
      ? 'Resume interrupted run? — $inFlightTaskId, $inFlightStepCount step${inFlightStepCount == 1 ? '' : 's'} were in flight'
      : 'Resume interrupted run? — $inFlightStepCount step${inFlightStepCount == 1 ? '' : 's'} were in flight';
}

/// Durable append-only write-ahead log (`.dodroide/goals/<id>/journal.wal`).
///
/// Every append writes a single JSON line and flushes/fsyncs to disk via
/// `RandomAccessFile.flush()` so a `kill -9` never loses the pre-write record.
class StepJournal {
  StepJournal({required this.projectRootPath});

  final String projectRootPath;
  int _seq = 0;

  String walPath(String goalId) =>
      p.join(projectRootPath, '.dodroide', 'goals', goalId, 'journal.wal');

  static String sha256Of(String content) =>
      sha256.convert(utf8.encode(content)).toString();

  Future<WalEntry> append(
    String goalId, {
    required WalEventKind kind,
    String? taskId,
    String? toolName,
    String? targetPath,
    String? contentHash,
    String? checkpointId,
    String? note,
  }) async {
    final file = File(walPath(goalId));
    await file.parent.create(recursive: true);
    if (_seq == 0 && await file.exists()) {
      final existing = await readAll(goalId);
      if (existing.isNotEmpty) _seq = existing.last.seq;
    }
    _seq++;
    final entry = WalEntry(
      seq: _seq,
      ts: DateTime.now(),
      kind: kind,
      taskId: taskId,
      toolName: toolName,
      targetPath: targetPath,
      contentHash: contentHash,
      checkpointId: checkpointId,
      note: note,
    );
    final raf = await file.open(mode: FileMode.writeOnlyAppend);
    try {
      await raf.writeString('${jsonEncode(entry.toJson())}\n');
      await raf.flush();
    } finally {
      await raf.close();
    }
    return entry;
  }

  /// Logs intended file write (`path` + SHA-256 hash) BEFORE mutating disk.
  Future<WalEntry> recordIntendedWrite(
    String goalId, {
    required String taskId,
    required String relativePath,
    required String intendedContent,
    String? checkpointId,
  }) => append(
    goalId,
    kind: WalEventKind.intendedWrite,
    taskId: taskId,
    targetPath: relativePath,
    contentHash: sha256Of(intendedContent),
    checkpointId: checkpointId,
    note: 'Pre-write intent recorded',
  );

  Future<List<WalEntry>> readAll(String goalId) async {
    final file = File(walPath(goalId));
    if (!await file.exists()) return const [];
    final raw = await file.readAsString();
    final out = <WalEntry>[];
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      try {
        out.add(WalEntry.fromJson(jsonDecode(trimmed) as Map<String, dynamic>));
      } catch (_) {
        // Ignore truncated trailing line left by a hard kill mid-append.
      }
    }
    return out;
  }

  /// Compares `journal.wal` against [goal] on relaunch, rolls back partial
  /// file writes via [checkpointManager], and logs `process_death` forensics.
  Future<RecoveryReport> analyzeAndRecover({
    required GoalRecord goal,
    CheckpointManager? checkpointManager,
    void Function(Map<String, dynamic> event)? onForensicLog,
  }) async {
    final entries = await readAll(goal.id);
    if (entries.isEmpty) {
      return RecoveryReport(
        goalId: goal.id,
        detectedProcessDeath: false,
        inFlightTaskId: null,
        inFlightStepCount: 0,
        rolledBackFiles: const [],
        journalTail: const [],
      );
    }

    final last = entries.last;
    final endedCleanly =
        last.kind == WalEventKind.cleanShutdown ||
        goal.status == GoalStatus.done ||
        goal.status == GoalStatus.failed;

    final openSteps = <WalEntry>[];
    final openWrites = <String, WalEntry>{};
    String? latestTask;

    for (final e in entries) {
      if (e.taskId != null) latestTask = e.taskId;
      switch (e.kind) {
        case WalEventKind.stepStart:
        case WalEventKind.toolStart:
        case WalEventKind.modelStart:
          openSteps.add(e);
          break;
        case WalEventKind.stepEnd:
        case WalEventKind.toolEnd:
        case WalEventKind.modelEnd:
          if (openSteps.isNotEmpty) openSteps.removeLast();
          break;
        case WalEventKind.intendedWrite:
          if (e.targetPath != null) openWrites[e.targetPath!] = e;
          break;
        case WalEventKind.writeCompleted:
          if (e.targetPath != null) openWrites.remove(e.targetPath!);
          break;
        default:
          break;
      }
    }

    final rolledBack = <String>[];
    if (!endedCleanly && openWrites.isNotEmpty) {
      if (checkpointManager != null) {
        await checkpointManager.loadFromDisk(goal.id);
      }
      for (final writeEntry in openWrites.values) {
        final rel = writeEntry.targetPath!;
        final targetFile = File(p.join(projectRootPath, rel));
        final exists = await targetFile.exists();
        final actualHash = exists
            ? sha256Of(await targetFile.readAsString())
            : null;
        if (actualHash != writeEntry.contentHash) {
          // Hash mismatch = partial/corrupt write -> roll back from checkpoint.
          if (checkpointManager != null &&
              checkpointManager.checkpoints.isNotEmpty) {
            final cpId =
                writeEntry.checkpointId ??
                checkpointManager.checkpoints.last.id;
            final plan = checkpointManager.planRollback(checkpointId: cpId);
            final res = await checkpointManager.executeRollback(plan: plan);
            if (res.applied) {
              rolledBack.addAll(res.restoredFiles);
            }
          } else if (exists) {
            await targetFile.delete();
            rolledBack.add(rel);
          }
        }
      }
    }

    final tail = entries.length > 20
        ? entries.sublist(entries.length - 20)
        : entries;
    Map<String, dynamic>? forensic;

    if (!endedCleanly &&
        (goal.status == GoalStatus.running || openSteps.isNotEmpty)) {
      forensic = {
        'event': 'process_death',
        'goalId': goal.id,
        'inFlightTaskId': latestTask,
        'inFlightSteps': openSteps.length,
        'rolledBackFiles': rolledBack,
        'ts': DateTime.now().toIso8601String(),
        'tail': tail.map((e) => e.toJson()).toList(),
      };
      onForensicLog?.call(forensic);
      await append(
        goal.id,
        kind: WalEventKind.processDeath,
        taskId: latestTask,
        note:
            'Detected unclean termination (${openSteps.length} in-flight, ${rolledBack.length} rolled back)',
      );
    }

    return RecoveryReport(
      goalId: goal.id,
      detectedProcessDeath: !endedCleanly && forensic != null,
      inFlightTaskId: latestTask,
      inFlightStepCount: openSteps.length,
      rolledBackFiles: rolledBack,
      journalTail: tail,
      forensicEvent: forensic,
    );
  }

  /// Debug test hook simulating `kill -9` mid-tool-call with a partial write.
  Future<void> simulateProcessDeathMidToolCall({
    required String goalId,
    required String taskId,
    required String relativePath,
    required String intendedContent,
    required String partialCorruptContent,
    CheckpointManager? checkpointManager,
  }) async {
    CheckpointRecord? cp;
    if (checkpointManager != null) {
      cp = await checkpointManager.createCheckpoint(
        goalId: goalId,
        taskId: taskId,
        stepLabel: 'pre-kill-test',
        filesTouched: [relativePath],
      );
    }
    await append(
      goalId,
      kind: WalEventKind.stepStart,
      taskId: taskId,
      note: 'Simulated step start',
    );
    await append(
      goalId,
      kind: WalEventKind.toolStart,
      taskId: taskId,
      toolName: 'write_file',
      targetPath: relativePath,
    );
    await recordIntendedWrite(
      goalId,
      taskId: taskId,
      relativePath: relativePath,
      intendedContent: intendedContent,
      checkpointId: cp?.id,
    );
    // Write truncated/corrupt partial content without recording writeCompleted
    // or cleanShutdown — mirrors kill -9 mid-write.
    final file = File(p.join(projectRootPath, relativePath));
    await file.parent.create(recursive: true);
    await file.writeAsString(partialCorruptContent, flush: true);
  }
}
