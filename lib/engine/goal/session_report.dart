import 'dart:io';
import 'package:path/path.dart' as p;
import '../../core/security/secret_guard.dart';
import 'goal_models.dart';

/// Generates secret-scanned **Session Reports** (Markdown + PR description format) (§E).
class SessionReportGenerator {
  SessionReportGenerator({SecretGuard? secretGuard})
    : _secretGuard = secretGuard ?? SecretGuard();

  final SecretGuard _secretGuard;

  /// Generates a full, sanitized Markdown report for [goal].
  ({String markdown, int redactedCount, List<String> redactedLabels}) buildMarkdown(
    GoalRecord goal, {
    double? estimatedCostUsd,
    String? wakeLockSummary,
    String? diffPatch,
  }) {
    final elapsedMin = (goal.completedAt ?? DateTime.now())
        .difference(goal.createdAt)
        .inMinutes;

    final buf = StringBuffer()
      ..writeln('# Session Report — ${goal.id}')
      ..writeln()
      ..writeln('**Goal:** ${goal.goal}')
      ..writeln('**Status:** `${goal.status.name}`')
      ..writeln('**Base branch:** `${goal.baseBranch}`')
      ..writeln('**Duration:** ${elapsedMin < 1 ? '<1' : elapsedMin} min')
      ..writeln('**Total tokens:** ${goal.tokenUsed}')
      ..writeln(
        '**Estimated cost:** ${estimatedCostUsd != null ? '\$${estimatedCostUsd.toStringAsFixed(2)}' : '\$0.00 — free pool'}',
      )
      ..writeln(
        '**Auto-approved:** ${goal.autoApprovedCount} (${goal.tier1AutoApprovedCount} Tier-1)',
      )
      ..writeln('**Escalations:** ${goal.escalatedTasksCount}');
    if (wakeLockSummary != null && wakeLockSummary.isNotEmpty) {
      buf.writeln('**Power / WakeLock:** $wakeLockSummary');
    }

    buf
      ..writeln()
      ..writeln('## Tokens per Tier')
      ..writeln();
    for (final tier in const ['strong', 'mid', 'cheap', 'local']) {
      buf.writeln('- **$tier:** ${goal.tokensByTier[tier] ?? 0}');
    }

    buf
      ..writeln()
      ..writeln('## Tasks (${goal.completedTaskCount}/${goal.totalTaskCount})')
      ..writeln();
    for (final t in goal.plan) {
      buf
        ..writeln('### ${t.id}: ${t.title} — `${t.status.name}`')
        ..writeln('- Worker: `${t.assignedWorker ?? 'unassigned'}` · Attempts: ${t.attempts}');
      if (t.workerSummary != null && t.workerSummary!.isNotEmpty) {
        buf.writeln('- Summary: ${t.workerSummary}');
      }
      if (t.verdict != null) {
        for (final item in t.verdict!.items) {
          buf.writeln(
            '  - ${item.pass ? '✔' : '✘'} ${item.criterion} — `${item.evidence}`',
          );
        }
      }
      buf.writeln();
    }

    if (goal.filesChanged.isNotEmpty) {
      buf
        ..writeln('## Files Changed (${goal.filesChanged.length})')
        ..writeln();
      for (final f in goal.filesChanged) {
        buf.writeln('- `$f`');
      }
      buf.writeln();
    }

    buf
      ..writeln('## Supervisor Decisions Timeline')
      ..writeln();
    for (final ev in goal.history) {
      buf.writeln(
        '- `${ev.ts.toIso8601String()}` **[${ev.actor.name}]** (${ev.event}): ${ev.note}',
      );
    }

    if (diffPatch != null && diffPatch.trim().isNotEmpty) {
      buf
        ..writeln()
        ..writeln('## Cumulative Diff')
        ..writeln('```diff')
        ..writeln(diffPatch)
        ..writeln('```');
    }

    final raw = buf.toString();
    final findings = _secretGuard.scan(raw);
    final sanitized = _secretGuard.redact(raw);
    final labels = findings.map((f) => f.label).toSet().toList();

    final finalMd = StringBuffer(sanitized)
      ..writeln()
      ..writeln('---')
      ..writeln(
        findings.isEmpty
            ? '_SecretGuard scan: 0 hits._'
            : '_SecretGuard scan: ${findings.length} hit(s) masked (${labels.join(', ')})._',
      );

    return (
      markdown: finalMd.toString(),
      redactedCount: findings.length,
      redactedLabels: labels,
    );
  }

  /// Generates PR-description format (`### Summary / ### Changes / ### Test plan`).
  String buildPrDescription(GoalRecord goal) {
    final buf = StringBuffer()
      ..writeln('### Summary')
      ..writeln(goal.goal)
      ..writeln()
      ..writeln('### Changes');
    if (goal.filesChanged.isEmpty) {
      buf.writeln('- ${goal.completedTaskCount}/${goal.totalTaskCount} tasks completed');
    } else {
      for (final f in goal.filesChanged) {
        buf.writeln('- `$f`');
      }
    }
    buf
      ..writeln()
      ..writeln('### Test plan');
    for (final t in goal.plan) {
      final mark = t.status == GoalTaskStatus.done ? 'x' : ' ';
      buf.writeln('- [$mark] ${t.id}: ${t.title}');
    }
    return _secretGuard.redact(buf.toString());
  }

  /// Auto-exports sanitized report to `<baseDir>/DoDroide/goals/<goal_id>.md`.
  Future<File> writeReportFile({
    required Directory baseDir,
    required GoalRecord goal,
    double? estimatedCostUsd,
    String? wakeLockSummary,
  }) async {
    final built = buildMarkdown(
      goal,
      estimatedCostUsd: estimatedCostUsd,
      wakeLockSummary: wakeLockSummary,
    );
    final outDir = Directory(p.join(baseDir.path, 'DoDroide', 'goals'));
    await outDir.create(recursive: true);
    final file = File(p.join(outDir.path, '${goal.id}.md'));
    await file.writeAsString(built.markdown, flush: true);
    return file;
  }
}
