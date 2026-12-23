import 'package:flutter/foundation.dart';

enum SlashCommandSource { builtIn, skill }

@immutable
class SlashCommandEntry {
  const SlashCommandEntry({
    required this.name,
    required this.description,
    required this.source,
    this.promptTemplate,
  });

  /// Always starts with `/`, e.g. `/commit`.
  final String name;
  final String description;
  final SlashCommandSource source;
  final String? promptTemplate;
}

class SlashCommandRegistry {
  const SlashCommandRegistry._();

  static const List<SlashCommandEntry> builtIns = [
    SlashCommandEntry(
      name: '/init',
      description: 'Generate project context summary',
      source: SlashCommandSource.builtIn,
    ),
    SlashCommandEntry(
      name: '/undo',
      description: 'Revert the last agent file edit',
      source: SlashCommandSource.builtIn,
    ),
    SlashCommandEntry(
      name: '/redo',
      description: 'Re-apply the last undone edit',
      source: SlashCommandSource.builtIn,
    ),
    SlashCommandEntry(
      name: '/compact',
      description: 'Compress chat history to save context tokens',
      source: SlashCommandSource.builtIn,
    ),
    SlashCommandEntry(
      name: '/pull',
      description: 'Pull latest commits from linked GitHub branch',
      source: SlashCommandSource.builtIn,
    ),
    SlashCommandEntry(
      name: '/commit',
      description: 'Auto-generate commit message from diff and stage commit',
      source: SlashCommandSource.builtIn,
    ),
    SlashCommandEntry(
      name: '/push',
      description: 'Push commit to GitHub remote (asks approval first)',
      source: SlashCommandSource.builtIn,
    ),
    SlashCommandEntry(
      name: '/connect',
      description: 'Connect GitHub token or configure LLM API keys',
      source: SlashCommandSource.builtIn,
    ),
    SlashCommandEntry(
      name: '/browser',
      description: 'Run a browser automation task or open Browser tab',
      source: SlashCommandSource.builtIn,
    ),
    SlashCommandEntry(
      name: '/plan',
      description: 'Switch to Plan mode and create phased plan artifact',
      source: SlashCommandSource.builtIn,
    ),
    SlashCommandEntry(
      name: '/learn',
      description: 'Save a project note into persistent agent memory',
      source: SlashCommandSource.builtIn,
    ),
    SlashCommandEntry(
      name: '/clear',
      description: 'Clear the current chat session',
      source: SlashCommandSource.builtIn,
    ),
  ];

  /// Fuzzy-filters commands & skills (prefix matches rank before subsequence matches).
  static List<SlashCommandEntry> filter(
    String rawQuery, {
    List<SlashCommandEntry> skills = const [],
  }) {
    final all = [...builtIns, ...skills];
    final q = rawQuery.trim().toLowerCase().replaceFirst(RegExp(r'^/+'), '');
    if (q.isEmpty) return all;

    final scored = <({SlashCommandEntry entry, int score})>[];
    for (final entry in all) {
      final nameClean = entry.name.toLowerCase().substring(1);
      final descLower = entry.description.toLowerCase();
      int score = 0;
      if (nameClean.startsWith(q)) {
        score = 100 - (nameClean.length - q.length);
      } else if (nameClean.contains(q)) {
        score = 60;
      } else if (_isSubsequence(q, nameClean)) {
        score = 40;
      } else if (descLower.contains(q)) {
        score = 20;
      }
      if (score > 0) {
        scored.add((entry: entry, score: score));
      }
    }

    scored.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      return a.entry.name.compareTo(b.entry.name);
    });
    return scored.map((e) => e.entry).toList();
  }

  static bool _isSubsequence(String needle, String haystack) {
    var i = 0;
    for (var j = 0; j < haystack.length && i < needle.length; j++) {
      if (haystack[j] == needle[i]) i++;
    }
    return i == needle.length;
  }
}
