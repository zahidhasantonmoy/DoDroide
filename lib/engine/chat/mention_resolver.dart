import 'package:flutter/foundation.dart';
import '../index/codebase_chunker.dart';

enum MentionKind { file, symbol, folder, task, agent }

@immutable
class MentionItem {
  const MentionItem({
    required this.kind,
    required this.label,
    required this.target,
    this.detail = '',
  });

  final MentionKind kind;
  final String label; // e.g. @file, @AuthService, @Supervisor
  final String target;
  final String detail;
}

@immutable
class ClickableCodeRef {
  const ClickableCodeRef({
    required this.rawMatch,
    required this.filePath,
    required this.line,
  });

  final String rawMatch;
  final String filePath;
  final int line;
}

/// Resolves `@-mentions` (`@file`, `@symbol`, `@folder`, `@task`, `@agent`)
/// and extracts clickable `path/to/file.ext:LINE` links from agent output (§9).
class MentionResolver {
  const MentionResolver();

  static final RegExp codeRefRegex = RegExp(
    r'([A-Za-z0-9_./\\-]+\.[A-Za-z]{1,8}):(\d+)',
  );

  /// Extracts all clickable `path/to/file.ext:LINE` references in [text].
  static List<ClickableCodeRef> extractCodeRefs(String text) {
    final out = <ClickableCodeRef>[];
    for (final m in codeRefRegex.allMatches(text)) {
      final path = m.group(1)!.replaceAll('\\', '/');
      final line = int.tryParse(m.group(2)!) ?? 1;
      out.add(ClickableCodeRef(rawMatch: m.group(0)!, filePath: path, line: line));
    }
    return out;
  }

  /// Fuzzy-filters mention candidates across all 5 normative kinds.
  List<MentionItem> suggest({
    required String query,
    List<String> files = const [],
    List<CodeChunk> symbols = const [],
    List<String> folders = const [],
    List<String> taskIds = const [],
    List<String> agents = const ['Supervisor', 'Verifier', 'W1', 'W2', 'W3'],
  }) {
    final q = query.trim().toLowerCase().replaceFirst(RegExp(r'^@+'), '');
    final all = <MentionItem>[
      for (final a in agents)
        MentionItem(
          kind: MentionKind.agent,
          label: '@$a',
          target: a,
          detail: a == 'Supervisor' ? 'Inbox scope route' : 'Inbox task route',
        ),
      for (final t in taskIds)
        MentionItem(kind: MentionKind.task, label: '@$t', target: t),
      for (final f in files)
        MentionItem(kind: MentionKind.file, label: '@$f', target: f),
      for (final d in folders)
        MentionItem(kind: MentionKind.folder, label: '@$d/', target: d),
      for (final s in symbols)
        if (s.symbol.isNotEmpty && !s.symbol.startsWith('window_'))
          MentionItem(
            kind: MentionKind.symbol,
            label: '@${s.symbol}',
            target: s.citation,
            detail: s.filePath,
          ),
    ];

    if (q.isEmpty) return all.take(25).toList();
    return all
        .where(
          (i) =>
              i.label.toLowerCase().contains(q) ||
              i.target.toLowerCase().contains(q),
        )
        .take(25)
        .toList();
  }

  /// Formats a `@file` injection: full content if ≤ 500 lines, else top snippet.
  static String formatFileInjection(String filePath, String content) {
    final lines = content.split('\n');
    if (lines.length <= 500) {
      return '[@file:$filePath]\n$content';
    }
    final clipped = lines.take(500).join('\n');
    return '[@file:$filePath (top 500/${lines.length} lines)]\n$clipped';
  }
}
