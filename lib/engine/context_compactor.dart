import 'package:flutter/foundation.dart';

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
    this.tokenBudget = 16000,
    this.autoCompactRatio = 0.8,
    this.keepRecentMessages = 6,
  });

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
    final nonSystem = messages.where((m) => m['role'] != 'system').toList();
    if (nonSystem.length <= keepRecentMessages) {
      return CompactionResult(
        messages: messages,
        tokensBefore: before,
        tokensAfter: before,
        compactedCount: 0,
      );
    }

    final splitIdx = nonSystem.length - keepRecentMessages;
    final oldTurns = nonSystem.sublist(0, splitIdx);
    final recentTurns = nonSystem.sublist(splitIdx);

    final summaryBuf = StringBuffer()..writeln('<compacted_context>');
    for (final m in oldTurns) {
      final role = m['role'] ?? 'msg';
      final raw = (m['content'] ?? '')
          .toString()
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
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
