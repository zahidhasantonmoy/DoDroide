import 'package:flutter/foundation.dart';

enum AutoCompactAction { none, compactNow, pauseCompactResume }

@immutable
class CompactionResult {
  const CompactionResult({
    required this.messages,
    required this.tokensBefore,
    required this.tokensAfter,
    required this.compactedCount,
  });

  final List<Map<String, dynamic>> messages;
  final int tokensBefore;
  final int tokensAfter;
  final int compactedCount;

  bool get didCompact => compactedCount > 0;
}

/// Lightweight token-budget tracker and deterministic `/compact` context compressor.
class ContextCompactor {
  const ContextCompactor({
    this.tokenBudget = defaultTokenBudget,
    this.autoCompactRatio = 0.8,
    this.keepRecentMessages = 6,
  });

  /// Floor for a model whose window is unknown or genuinely small.
  ///
  /// This used to be the only value: hardcoded at every call site, so the
  /// agent discarded context at ~12.8k tokens no matter how large the model's
  /// window actually was.
  static const int defaultTokenBudget = 16000;

  /// Smallest budget worth running; below this compaction thrashes.
  static const int minTokenBudget = 8000;

  /// Builds a compactor for a model's context window.
  ///
  /// [contextWindow] is the model's total window; the budget keeps a margin
  /// for the reply so a full context cannot leave no room to answer in.
  factory ContextCompactor.forContextWindow(
    int? contextWindow, {
    double reserveForReply = 0.25,
    double autoCompactRatio = 0.8,
    int keepRecentMessages = 6,
  }) {
    if (contextWindow == null) {
      return const ContextCompactor();
    }
    final usable = (contextWindow * (1 - reserveForReply)).floor();
    return ContextCompactor(
      tokenBudget: usable < minTokenBudget ? minTokenBudget : usable,
      autoCompactRatio: autoCompactRatio,
      keepRecentMessages: keepRecentMessages,
    );
  }

  final int tokenBudget;
  final double autoCompactRatio;
  final int keepRecentMessages;

  int estimateTokens(List<Map<String, dynamic>> messages) {
    var chars = 0;
    for (final msg in messages) {
      chars += (msg['content']?.toString().length ?? 0);
      if (msg['tool_calls'] != null) {
        chars += msg['tool_calls'].toString().length;
      }
    }
    return (chars / 4).ceil();
  }

  double usageRatio(List<Map<String, dynamic>> messages) {
    return (estimateTokens(messages) / tokenBudget).clamp(0.0, 1.0);
  }

  bool needsAutoCompact(List<Map<String, dynamic>> messages) {
    return estimateTokens(messages) >= (tokenBudget * autoCompactRatio);
  }

  /// Checks **actual** router-reported token usage against `context_limit` (§3):
  /// - `>= 0.80`: compact with rolling summary (logged, JSON contract intact).
  /// - `>= 0.95`: hard-pause worker → compact → resume (never truncate silently).
  AutoCompactAction evaluateActualUsage({
    required int actualTokensUsed,
    required int modelContextLimit,
  }) {
    if (modelContextLimit <= 0) return AutoCompactAction.none;
    final ratio = actualTokensUsed / modelContextLimit;
    if (ratio >= 0.95) return AutoCompactAction.pauseCompactResume;
    if (ratio >= 0.80) return AutoCompactAction.compactNow;
    return AutoCompactAction.none;
  }

  CompactionResult compact(List<Map<String, dynamic>> messages) {
    final before = estimateTokens(messages);
    if (messages.length <= keepRecentMessages + 1) {
      return CompactionResult(
        messages: messages,
        tokensBefore: before,
        tokensAfter: before,
        compactedCount: 0,
      );
    }

    final systemMsgs = messages.where((m) => m['role'] == 'system').toList();
    final nonSystem = messages
        .where(
          (m) =>
              m['role'] != 'system' &&
              ((m['content']?.toString().trim().isNotEmpty ?? false) ||
                  m['tool_calls'] != null),
        )
        .toList();
    if (nonSystem.length <= keepRecentMessages) {
      return CompactionResult(
        messages: [...systemMsgs, ...nonSystem],
        tokensBefore: before,
        tokensAfter: estimateTokens([...systemMsgs, ...nonSystem]),
        compactedCount: messages.length - (systemMsgs.length + nonSystem.length),
      );
    }

    var splitIdx = nonSystem.length - keepRecentMessages;
    // Prefer starting recentTurns at a user message boundary so we never keep
    // an orphaned assistant/tool reply without its originating prompt.
    while (splitIdx > 0 && nonSystem[splitIdx]['role'] != 'user') {
      splitIdx--;
    }
    if (splitIdx == 0) {
      splitIdx = nonSystem.length - keepRecentMessages;
    }
    final oldTurns = nonSystem.sublist(0, splitIdx);
    final recentTurns = nonSystem.sublist(splitIdx);

    final summaryBuf = StringBuffer()..writeln('<compacted_context>');
    for (final m in oldTurns) {
      final role = m['role'] ?? 'msg';
      final rawText = (m['content'] ?? '').toString();
      final lower = rawText.toLowerCase();
      final isHtmlDump =
          role == 'tool' &&
          rawText.length > 300 &&
          (lower.contains('<!doctype html') || lower.contains('<html'));
      if (isHtmlDump) {
        summaryBuf.writeln(
          '- [$role] [HTML page omitted — ${rawText.length} chars]',
        );
        continue;
      }
      final raw = rawText.replaceAll(RegExp(r'\s+'), ' ').trim();
      final clipped = raw.length > 140 ? '${raw.substring(0, 140)}…' : raw;
      if (clipped.isNotEmpty) {
        summaryBuf.writeln('- [$role] $clipped');
      }
    }
    summaryBuf.writeln('</compacted_context>');

    final compacted = <Map<String, dynamic>>[
      ...systemMsgs,
      {'role': 'assistant', 'content': summaryBuf.toString()},
      ...recentTurns,
    ];
    final after = estimateTokens(compacted);
    return CompactionResult(
      messages: compacted,
      tokensBefore: before,
      tokensAfter: after,
      compactedCount: oldTurns.length,
    );
  }
}
