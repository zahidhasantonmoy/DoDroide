import 'goal_models.dart';

/// Deterministic context-window manager & compaction engine (zero AI) (§7).
///
/// Builds fresh per-task handoff packets, trims diffs/verify tails/summaries,
/// enforces smallest-model context caps across rotating keys, and logs EVERY
/// truncation (`truncated: <field, removed_chars>`).
class Curator {
  const Curator({
    this.maxVerifyLines = 100,
    this.maxDiffLines = 400,
    this.maxWorkerSummaryWords = 150,
    this.maxDepSummaryWords = 120,
    this.maxJournalTailEntries = 30,
    this.maxHistoryWindow = 10,
    this.onTruncation,
  });

  final int maxVerifyLines;
  final int maxDiffLines;
  final int maxWorkerSummaryWords;
  final int maxDepSummaryWords;
  final int maxJournalTailEntries;
  final int maxHistoryWindow;
  final void Function(String field, int removedChars)? onTruncation;

  /// Builds the normative fresh-session handoff packet for [task] (§7).
  String buildHandoffPacket({
    required GoalRecord goal,
    required GoalTask task,
    required String journalContent,
    List<String> retrievedChunks = const [],
    int? contextLimitTokens,
  }) {
    final depSummaries = <String>[];
    for (final depId in task.deps) {
      final dep = goal.taskById(depId);
      if (dep == null || dep.status != GoalTaskStatus.done) continue;
      final rawSummary = dep.workerSummary ?? 'Completed.';
      depSummaries.add(
        '- ${dep.id} (${dep.title}): ${compactWords(rawSummary, maxDepSummaryWords, field: 'dep_summary:${dep.id}')}',
      );
    }

    final journalTail = tailLines(
      journalContent,
      maxJournalTailEntries,
      field: 'journal_tail',
    );

    final allowlistLine = goal.unattended.isActive()
        ? 'Unattended Mode ON (risk <= ${goal.unattended.riskThreshold}): ${goal.unattended.allowlist.join(', ')}'
        : 'Unattended Mode OFF (Tier-1/Tier-2 require approval).';

    final packet = StringBuffer()
      ..writeln('# Handoff Packet — ${task.id}: ${task.title}')
      ..writeln('Goal: ${goal.goal}')
      ..writeln('Detail: ${task.detail}')
      ..writeln('Acceptance criteria:')
      ..writeln(task.acceptance.map((c) => '- $c').join('\n'));
    if (task.verifyCmd != null && task.verifyCmd!.isNotEmpty) {
      packet.writeln('Verify command: `${task.verifyCmd}`');
    }
    if (task.lockedFiles.isNotEmpty) {
      packet.writeln('Locked files: ${task.lockedFiles.join(', ')}');
    }
    if (retrievedChunks.isNotEmpty) {
      packet
        ..writeln()
        ..writeln('## Relevant Codebase Index Chunks')
        ..writeln(retrievedChunks.join('\n\n'));
    }
    if (task.lastDirective != null && task.lastDirective!.isNotEmpty) {
      packet.writeln('Supervisor directive: ${task.lastDirective}');
    }
    if (depSummaries.isNotEmpty) {
      packet
        ..writeln()
        ..writeln('## Completed Dependencies')
        ..writeln(depSummaries.join('\n'));
    }
    if (journalTail.trim().isNotEmpty) {
      packet
        ..writeln()
        ..writeln('## Goal Journal (tail)')
        ..writeln(journalTail);
    }
    packet
      ..writeln()
      ..writeln('## Guardrails')
      ..writeln(allowlistLine)
      ..writeln(
        'Read the journal above first. At task end, report <=3 bullet learnings.',
      );

    var result = packet.toString();
    if (contextLimitTokens != null && contextLimitTokens > 0) {
      final maxChars = (contextLimitTokens * 3).clamp(1200, 1000000);
      if (result.length > maxChars) {
        final removed = result.length - maxChars;
        result = '${result.substring(0, maxChars)}\n[truncated $removed chars]';
        onTruncation?.call('handoff_packet', removed);
      }
    }
    return result;
  }

  /// Compacts verify command output keeping head + tail (<=100 lines), eliding
  /// the middle with an explicit line count (§7).
  String compactVerifyOutput(String output) {
    final lines = output.split('\n');
    if (lines.length <= maxVerifyLines) return output;
    final headCount = maxVerifyLines ~/ 2;
    final tailCount = maxVerifyLines - headCount;
    final elidedCount = lines.length - headCount - tailCount;
    final compacted = [
      ...lines.take(headCount),
      '... [$elidedCount lines elided] ...',
      ...lines.skip(lines.length - tailCount),
    ].join('\n');
    final removed = output.length - compacted.length;
    if (removed > 0) {
      onTruncation?.call('verify_output_tail', removed);
    }
    return compacted;
  }

  /// Returns full diff if <=400 lines, otherwise stats-only summary (§7).
  String compactDiff(String diffText, {String? diffStat}) {
    final lines = diffText.split('\n');
    if (lines.length <= maxDiffLines) return diffText;
    final fallback = (diffStat != null && diffStat.trim().isNotEmpty)
        ? diffStat.trim()
        : '[Diff exceeds $maxDiffLines lines (${lines.length} lines) — stats-only mode]';
    final removed = diffText.length - fallback.length;
    if (removed > 0) {
      onTruncation?.call('diff', removed);
    }
    return fallback;
  }

  String compactWorkerSummary(String summary) =>
      compactWords(summary, maxWorkerSummaryWords, field: 'worker_summary');

  String compactWords(
    String text,
    int maxWords, {
    required String field,
  }) {
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.length <= maxWords) return text;
    final compacted = '${words.take(maxWords).join(' ')}…';
    final removed = text.length - compacted.length;
    if (removed > 0) {
      onTruncation?.call(field, removed);
    }
    return compacted;
  }

  String tailLines(
    String text,
    int maxLines, {
    required String field,
  }) {
    final lines = text.split('\n');
    if (lines.length <= maxLines) return text;
    final compacted = lines.sublist(lines.length - maxLines).join('\n');
    final removed = text.length - compacted.length;
    if (removed > 0) {
      onTruncation?.call(field, removed);
    }
    return compacted;
  }

  /// Keeps last [maxHistoryWindow] events plus a rolling one-line summary.
  List<GoalHistoryEvent> compactHistory(List<GoalHistoryEvent> events) {
    if (events.length <= maxHistoryWindow) return events;
    final olderCount = events.length - maxHistoryWindow;
    final summary = GoalHistoryEvent(
      ts: events[olderCount - 1].ts,
      actor: GoalActor.dispatcher,
      event: 'summary',
      note: '[$olderCount earlier events compacted]',
    );
    return [summary, ...events.sublist(olderCount)];
  }
}
