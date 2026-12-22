import 'package:flutter/foundation.dart';

enum DiffLineKind { context, added, removed }

@immutable
class DiffLine {
  const DiffLine({
    required this.kind,
    required this.text,
    this.oldLineNo,
    this.newLineNo,
  });

  final DiffLineKind kind;
  final String text;
  final int? oldLineNo;
  final int? newLineNo;
}

@immutable
class DiffHunk {
  const DiffHunk({
    required this.id,
    required this.oldStart,
    required this.oldCount,
    required this.newStart,
    required this.newCount,
    required this.lines,
    this.accepted = true,
  });

  final String id;
  final int oldStart;
  final int oldCount;
  final int newStart;
  final int newCount;
  final List<DiffLine> lines;
  final bool accepted;

  String get header => '@@ -$oldStart,$oldCount +$newStart,$newCount @@';

  DiffHunk copyWith({bool? accepted}) => DiffHunk(
    id: id,
    oldStart: oldStart,
    oldCount: oldCount,
    newStart: newStart,
    newCount: newCount,
    lines: lines,
    accepted: accepted ?? this.accepted,
  );
}

@immutable
class FileDiff {
  const FileDiff({
    required this.relativePath,
    required this.originalContent,
    required this.modifiedContent,
    required this.hunks,
  });

  final String relativePath;
  final String originalContent;
  final String modifiedContent;
  final List<DiffHunk> hunks;

  int get addedCount => hunks
      .expand((h) => h.lines)
      .where((l) => l.kind == DiffLineKind.added)
      .length;
  int get removedCount => hunks
      .expand((h) => h.lines)
      .where((l) => l.kind == DiffLineKind.removed)
      .length;
}

/// Lightweight pure-Dart line-level diff engine with per-hunk Accept/Reject reconstruction.
class DiffEngine {
  const DiffEngine._();

  static FileDiff compute({
    required String relativePath,
    required String originalContent,
    required String modifiedContent,
    int contextLines = 2,
  }) {
    final a = originalContent.isEmpty
        ? const <String>[]
        : originalContent.split('\n');
    final b = modifiedContent.isEmpty
        ? const <String>[]
        : modifiedContent.split('\n');

    final raw = _diffLines(a, b);
    final hunks = _groupIntoHunks(raw, contextLines: contextLines);
    return FileDiff(
      relativePath: relativePath,
      originalContent: originalContent,
      modifiedContent: modifiedContent,
      hunks: hunks,
    );
  }

  /// Applies only accepted hunks on top of [FileDiff.originalContent] (rejected hunks revert cleanly).
  static String applyHunks(
    FileDiff diff, {
    required Set<String> rejectedHunkIds,
  }) {
    final origLines = diff.originalContent.isEmpty
        ? <String>[]
        : diff.originalContent.split('\n');
    final out = <String>[];
    var origCursor = 0; // 0-indexed

    for (final hunk in diff.hunks) {
      final hunkOrigStartIdx = (hunk.oldStart - 1).clamp(0, origLines.length);
      while (origCursor < hunkOrigStartIdx) {
        out.add(origLines[origCursor]);
        origCursor++;
      }

      final rejected = rejectedHunkIds.contains(hunk.id);
      for (final line in hunk.lines) {
        if (rejected) {
          if (line.kind == DiffLineKind.context ||
              line.kind == DiffLineKind.removed) {
            out.add(line.text);
          }
        } else {
          if (line.kind == DiffLineKind.context ||
              line.kind == DiffLineKind.added) {
            out.add(line.text);
          }
        }
      }
      origCursor = (hunkOrigStartIdx + hunk.oldCount).clamp(
        0,
        origLines.length,
      );
    }

    while (origCursor < origLines.length) {
      out.add(origLines[origCursor]);
      origCursor++;
    }
    return out.join('\n');
  }

  static List<DiffLine> _diffLines(List<String> a, List<String> b) {
    final n = a.length;
    final m = b.length;

    // Classic LCS DP table (guarded for huge files to prevent OOM).
    if (n * m > 400000) {
      return [
        for (var i = 0; i < n; i++)
          DiffLine(kind: DiffLineKind.removed, text: a[i], oldLineNo: i + 1),
        for (var j = 0; j < m; j++)
          DiffLine(kind: DiffLineKind.added, text: b[j], newLineNo: j + 1),
      ];
    }

    final dp = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        if (a[i] == b[j]) {
          dp[i][j] = 1 + dp[i + 1][j + 1];
        } else {
          dp[i][j] = dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1];
        }
      }
    }

    final out = <DiffLine>[];
    var i = 0;
    var j = 0;
    while (i < n && j < m) {
      if (a[i] == b[j]) {
        out.add(
          DiffLine(
            kind: DiffLineKind.context,
            text: a[i],
            oldLineNo: i + 1,
            newLineNo: j + 1,
          ),
        );
        i++;
        j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        out.add(
          DiffLine(kind: DiffLineKind.removed, text: a[i], oldLineNo: i + 1),
        );
        i++;
      } else {
        out.add(
          DiffLine(kind: DiffLineKind.added, text: b[j], newLineNo: j + 1),
        );
        j++;
      }
    }
    while (i < n) {
      out.add(
        DiffLine(kind: DiffLineKind.removed, text: a[i], oldLineNo: i + 1),
      );
      i++;
    }
    while (j < m) {
      out.add(DiffLine(kind: DiffLineKind.added, text: b[j], newLineNo: j + 1));
      j++;
    }
    return out;
  }

  static List<DiffHunk> _groupIntoHunks(
    List<DiffLine> all, {
    required int contextLines,
  }) {
    final changeIndices = <int>[];
    for (var i = 0; i < all.length; i++) {
      if (all[i].kind != DiffLineKind.context) changeIndices.add(i);
    }
    if (changeIndices.isEmpty) return const [];

    final hunks = <DiffHunk>[];
    var groupStart = (changeIndices.first - contextLines).clamp(
      0,
      all.length - 1,
    );
    var groupEnd = (changeIndices.first + contextLines).clamp(
      0,
      all.length - 1,
    );

    for (var idx = 1; idx < changeIndices.length; idx++) {
      final ci = changeIndices[idx];
      final nextStart = (ci - contextLines).clamp(0, all.length - 1);
      if (nextStart <= groupEnd + 1) {
        groupEnd = (ci + contextLines).clamp(0, all.length - 1);
      } else {
        hunks.add(
          _buildHunk(
            'h_${hunks.length + 1}',
            all.sublist(groupStart, groupEnd + 1),
          ),
        );
        groupStart = nextStart;
        groupEnd = (ci + contextLines).clamp(0, all.length - 1);
      }
    }
    hunks.add(
      _buildHunk(
        'h_${hunks.length + 1}',
        all.sublist(groupStart, groupEnd + 1),
      ),
    );
    return hunks;
  }

  static DiffHunk _buildHunk(String id, List<DiffLine> lines) {
    final oldStart =
        lines
            .firstWhere(
              (l) => l.oldLineNo != null,
              orElse: () => const DiffLine(
                kind: DiffLineKind.context,
                text: '',
                oldLineNo: 1,
              ),
            )
            .oldLineNo ??
        1;
    final newStart =
        lines
            .firstWhere(
              (l) => l.newLineNo != null,
              orElse: () => const DiffLine(
                kind: DiffLineKind.context,
                text: '',
                newLineNo: 1,
              ),
            )
            .newLineNo ??
        1;
    final oldCount = lines.where((l) => l.kind != DiffLineKind.added).length;
    final newCount = lines.where((l) => l.kind != DiffLineKind.removed).length;
    return DiffHunk(
      id: id,
      oldStart: oldStart,
      oldCount: oldCount,
      newStart: newStart,
      newCount: newCount,
      lines: lines,
    );
  }
}
