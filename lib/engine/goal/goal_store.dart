import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'goal_models.dart';

/// Persists Goal Mode state under `<project>/.dodroide/goals/`.
///
/// Writes are strictly atomic (temp sibling file + rename) so an unexpected
/// process kill or power loss never leaves a truncated JSON file.
class GoalStore {
  GoalStore({
    required this.projectRootPath,
    this.maxJournalEntries = 60,
  });

  final String projectRootPath;
  final int maxJournalEntries;

  static const JsonEncoder _pretty = JsonEncoder.withIndent('  ');

  String get goalsRootDir => p.join(projectRootPath, '.dodroide', 'goals');
  String goalFilePath(String goalId) => p.join(goalsRootDir, '$goalId.json');
  String goalDataDir(String goalId) => p.join(goalsRootDir, goalId);
  String queuesFilePath(String goalId) =>
      p.join(goalDataDir(goalId), 'queues.json');
  String journalFilePath(String goalId) =>
      p.join(goalDataDir(goalId), 'journal.md');
  String journalArchivePath(String goalId) =>
      p.join(goalDataDir(goalId), 'journal-archive.md');

  /// Generates a deterministic-format unique Goal ID (`goal_YYYYMMDD_HHMM_SS`).
  static String generateGoalId([DateTime? now]) {
    final dt = now ?? DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'goal_${dt.year}${two(dt.month)}${two(dt.day)}_${two(dt.hour)}${two(dt.minute)}_${two(dt.second)}';
  }

  /// Atomically writes [record] and its `queues.json` snapshot.
  Future<void> save(GoalRecord record) async {
    await Directory(goalDataDir(record.id)).create(recursive: true);
    await _writeAtomic(
      goalFilePath(record.id),
      _pretty.convert(record.toJson()),
    );
    await _writeAtomic(
      queuesFilePath(record.id),
      _pretty.convert(record.queues.toJson()),
    );
  }

  /// Atomically persists only `queues.json` for fast queue transitions.
  Future<void> saveQueues(String goalId, GoalQueues queues) async {
    await Directory(goalDataDir(goalId)).create(recursive: true);
    await _writeAtomic(
      queuesFilePath(goalId),
      _pretty.convert(queues.toJson()),
    );
  }

  /// Loads a [GoalRecord] by ID, merging the latest `queues.json` if present.
  Future<GoalRecord?> load(String goalId) async {
    final file = File(goalFilePath(goalId));
    if (!await file.exists()) return null;
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      var record = GoalRecord.fromJson(decoded);
      final qFile = File(queuesFilePath(goalId));
      if (await qFile.exists()) {
        final qDecoded =
            jsonDecode(await qFile.readAsString()) as Map<String, dynamic>;
        record = record.copyWith(queues: GoalQueues.fromJson(qDecoded));
      }
      return record;
    } catch (_) {
      return null;
    }
  }

  /// Lists all goals stored in this project, newest first.
  Future<List<GoalRecord>> listGoals() async {
    final dir = Directory(goalsRootDir);
    if (!await dir.exists()) return const [];
    final results = <GoalRecord>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      final id = p.basenameWithoutExtension(entity.path);
      final loaded = await load(id);
      if (loaded != null) results.add(loaded);
    }
    results.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return results;
  }

  /// Returns the most recent interrupted goal (`running`/`paused`/`blocked`).
  Future<GoalRecord?> findInterruptedGoal() async {
    final all = await listGoals();
    for (final g in all) {
      if (g.isInterrupted) return g;
    }
    return null;
  }

  /// Deletes a goal record and its data directory.
  Future<void> delete(String goalId) async {
    final file = File(goalFilePath(goalId));
    if (await file.exists()) await file.delete();
    final dir = Directory(goalDataDir(goalId));
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// Reads the goal journal (`journal.md`), returning empty string if missing.
  Future<String> readJournal(String goalId) async {
    final file = File(journalFilePath(goalId));
    if (!await file.exists()) return '';
    return file.readAsString();
  }

  /// Appends 1..N bullet lines to `journal.md`, archiving oldest entries when
  /// the line count exceeds [maxJournalEntries].
  Future<void> appendJournal(
    String goalId, {
    required String actor,
    required List<String> bullets,
  }) async {
    if (bullets.isEmpty) return;
    await Directory(goalDataDir(goalId)).create(recursive: true);
    final ts = DateTime.now().toIso8601String();
    final existing = await readJournal(goalId);
    final lines = existing
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .toList();

    for (final b in bullets) {
      final clean = b.trim().replaceFirst(RegExp(r'^[-*]\s*'), '');
      if (clean.isNotEmpty) {
        lines.add('- [$ts] ($actor) $clean');
      }
    }

    if (lines.length > maxJournalEntries) {
      final overflowCount = lines.length - maxJournalEntries;
      final archived = lines.sublist(0, overflowCount);
      final archiveFile = File(journalArchivePath(goalId));
      final prevArchive = await archiveFile.exists()
          ? await archiveFile.readAsString()
          : '';
      await _writeAtomic(
        journalArchivePath(goalId),
        '$prevArchive${prevArchive.isEmpty ? '' : '\n'}${archived.join('\n')}\n',
      );
      lines.removeRange(0, overflowCount);
    }

    await _writeAtomic(journalFilePath(goalId), '${lines.join('\n')}\n');
  }

  Future<void> _writeAtomic(String targetPath, String content) async {
    final tmpPath = '$targetPath.tmp';
    final tmpFile = File(tmpPath);
    final raf = await tmpFile.open(mode: FileMode.write);
    try {
      await raf.writeString(content);
      await raf.flush();
    } finally {
      await raf.close();
    }
    final targetFile = File(targetPath);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    await tmpFile.rename(targetPath);
  }
}
