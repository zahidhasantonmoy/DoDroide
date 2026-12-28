import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../../core/security/secret_guard.dart';

/// Fixed sections of `.dodroide/LEARNINGS.md` (§6).
class LearningsSections {
  const LearningsSections._();

  static const String buildAndTest = 'Build & Test';
  static const String commonErrors = 'Common errors & fixes';
  static const String conventions = 'Project conventions';
  static const String userPreferences = 'User preferences';

  static const List<String> all = [
    buildAndTest,
    commonErrors,
    conventions,
    userPreferences,
  ];
}

@immutable
class LearningEntry {
  const LearningEntry({
    required this.id,
    required this.section,
    required this.text,
    required this.lastUsedAt,
    this.count = 1,
    this.pinned = false,
  });

  final String id;
  final String section;
  final String text;
  final DateTime lastUsedAt;
  final int count;
  final bool pinned;

  LearningEntry copyWith({
    String? text,
    DateTime? lastUsedAt,
    int? count,
    bool? pinned,
  }) => LearningEntry(
    id: id,
    section: section,
    text: text ?? this.text,
    lastUsedAt: lastUsedAt ?? this.lastUsedAt,
    count: count ?? this.count,
    pinned: pinned ?? this.pinned,
  );

  String formatMarkdown() {
    final pinTag = pinned ? ' [pinned]' : '';
    final countTag = count > 1 ? ' (×$count)' : '';
    return '- $text$countTag$pinTag';
  }
}

/// Manages persistent per-project `.dodroide/LEARNINGS.md` memory (§6).
///
/// - SecretGuard scans every auto-captured entry.
/// - Deduplicates & merges similar entries (`×N`, max 60 words).
/// - Archives entries unused > 30 days to `LEARNINGS-archive.md` (pinned exempt).
/// - Injects keyword-relevant excerpts (≤ 80 lines) into handoff packets.
class LearningsStore {
  LearningsStore({
    required this.projectRootPath,
    SecretGuard? secretGuard,
    this.autoLearnEnabled = true,
    this.maxWordsPerEntry = 60,
  }) : _secretGuard = secretGuard ?? SecretGuard();

  final String projectRootPath;
  final SecretGuard _secretGuard;
  bool autoLearnEnabled;
  final int maxWordsPerEntry;

  final List<LearningEntry> _entries = [];
  final List<LearningEntry> _archived = [];
  int _seq = 0;

  List<LearningEntry> get entries => List.unmodifiable(_entries);
  List<LearningEntry> get archived => List.unmodifiable(_archived);

  File get learningsFile =>
      File(p.join(projectRootPath, '.dodroide', 'LEARNINGS.md'));
  File get archiveFile =>
      File(p.join(projectRootPath, '.dodroide', 'LEARNINGS-archive.md'));

  /// Adds or merges an entry into [section], applying SecretGuard + 60-word cap.
  Future<LearningEntry?> recordLearning({
    required String section,
    required String rawText,
    bool isManual = false,
    bool pinned = false,
    DateTime? at,
  }) async {
    if (!isManual && !autoLearnEnabled) return null;
    final sanitized = _secretGuard.redact(rawText.trim());
    if (sanitized.isEmpty) return null;
    final words = sanitized.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final clipped = words.length > maxWordsPerEntry
        ? '${words.take(maxWordsPerEntry).join(' ')}…'
        : words.join(' ');
    final now = at ?? DateTime.now();

    // Deduplicate / merge identical or near-identical entry.
    final norm = clipped.toLowerCase();
    final idx = _entries.indexWhere(
      (e) => e.section == section && e.text.toLowerCase() == norm,
    );
    if (idx >= 0) {
      final merged = _entries[idx].copyWith(
        count: _entries[idx].count + 1,
        lastUsedAt: now,
        pinned: _entries[idx].pinned || pinned,
      );
      _entries[idx] = merged;
      await _persist();
      return merged;
    }

    _seq++;
    final entry = LearningEntry(
      id: 'lrn_$_seq',
      section: LearningsSections.all.contains(section)
          ? section
          : LearningsSections.conventions,
      text: clipped,
      lastUsedAt: now,
      pinned: pinned,
    );
    _entries.add(entry);
    await _persist();
    return entry;
  }

  void togglePin(String id) {
    final idx = _entries.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    _entries[idx] = _entries[idx].copyWith(pinned: !_entries[idx].pinned);
  }

  void deleteEntry(String id) => _entries.removeWhere((e) => e.id == id);

  /// Archives unpinned entries unused for more than [maxAgeDays] (default 30).
  Future<int> archiveStaleEntries({int maxAgeDays = 30, DateTime? now}) async {
    final cutoff = (now ?? DateTime.now()).subtract(Duration(days: maxAgeDays));
    final stale = _entries
        .where((e) => !e.pinned && e.lastUsedAt.isBefore(cutoff))
        .toList();
    if (stale.isEmpty) return 0;
    _archived.addAll(stale);
    _entries.removeWhere((e) => stale.any((s) => s.id == e.id));
    await _persist();
    await archiveFile.parent.create(recursive: true);
    await archiveFile.writeAsString(
      stale.map((e) => '[${e.section}] ${e.formatMarkdown()}').join('\n'),
      mode: FileMode.append,
    );
    return stale.length;
  }

  /// Selects keyword-relevant excerpt (≤ 80 lines) for handoff packet injection.
  ({String excerpt, List<String> sectionsUsed, int lineCount}) buildExcerpt(
    String taskKeywords, {
    int maxLines = 80,
  }) {
    final lower = taskKeywords.toLowerCase();
    final targetSections = <String>{};
    if (lower.contains('build') ||
        lower.contains('test') ||
        lower.contains('gradle') ||
        lower.contains('fail')) {
      targetSections.add(LearningsSections.buildAndTest);
      targetSections.add(LearningsSections.commonErrors);
    }
    if (targetSections.isEmpty) {
      targetSections.addAll(LearningsSections.all);
    }

    final lines = <String>[];
    final used = <String>[];
    for (final sec in LearningsSections.all) {
      if (!targetSections.contains(sec)) continue;
      final items = _entries.where((e) => e.section == sec).toList();
      if (items.isEmpty) continue;
      used.add(sec);
      lines.add('### $sec');
      for (final it in items) {
        lines.add(it.formatMarkdown());
        if (lines.length >= maxLines) break;
      }
      if (lines.length >= maxLines) break;
    }

    return (
      excerpt: lines.join('\n'),
      sectionsUsed: used,
      lineCount: lines.length,
    );
  }

  String renderMarkdown() {
    final buf = StringBuffer('# LEARNINGS\n\n');
    for (final sec in LearningsSections.all) {
      buf.writeln('## $sec');
      final items = _entries.where((e) => e.section == sec).toList();
      for (final it in items) {
        buf.writeln(it.formatMarkdown());
      }
      buf.writeln();
    }
    return buf.toString();
  }

  Future<void> _persist() async {
    await learningsFile.parent.create(recursive: true);
    await learningsFile.writeAsString(renderMarkdown(), flush: true);
  }
}
