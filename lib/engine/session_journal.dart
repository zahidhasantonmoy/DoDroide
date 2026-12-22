import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../features/storage/storage_backend.dart';

enum JournalEventType {
  runStarted,
  stepProgress,
  approvalPending,
  approvalResolved,
  runCompleted,
  runCancelled,
  runFailed,
}

@immutable
class JournalEvent {
  const JournalEvent({
    required this.sessionId,
    required this.projectName,
    required this.type,
    required this.stepIndex,
    required this.summary,
    required this.timestamp,
    this.payload = const {},
  });

  final String sessionId;
  final String projectName;
  final JournalEventType type;
  final int stepIndex;
  final String summary;
  final DateTime timestamp;
  final Map<String, dynamic> payload;

  Map<String, dynamic> toJson() => {
    'sessionId': sessionId,
    'projectName': projectName,
    'type': type.name,
    'stepIndex': stepIndex,
    'summary': summary,
    'timestamp': timestamp.toIso8601String(),
    'payload': payload,
  };

  factory JournalEvent.fromJson(Map<String, dynamic> json) {
    final typeName = json['type'] as String? ?? 'stepProgress';
    return JournalEvent(
      sessionId: json['sessionId'] as String,
      projectName: (json['projectName'] as String?) ?? 'project',
      type: JournalEventType.values.firstWhere(
        (e) => e.name == typeName,
        orElse: () => JournalEventType.stepProgress,
      ),
      stepIndex: (json['stepIndex'] as int?) ?? 0,
      summary: (json['summary'] as String?) ?? '',
      timestamp:
          DateTime.tryParse((json['timestamp'] as String?) ?? '') ??
          DateTime.now(),
      payload: Map<String, dynamic>.from((json['payload'] as Map?) ?? const {}),
    );
  }
}

@immutable
class IncompleteRunSummary {
  const IncompleteRunSummary({
    required this.sessionId,
    required this.projectName,
    required this.lastStepIndex,
    required this.lastSummary,
    required this.lastUpdatedAt,
    required this.journalPath,
  });

  final String sessionId;
  final String projectName;
  final int lastStepIndex;
  final String lastSummary;
  final DateTime lastUpdatedAt;
  final String journalPath;
}

/// Append-only JSONL session journal enabling exact Resume after OS kills or reboots.
class SessionJournal {
  SessionJournal(this._backend);

  final StorageBackend _backend;

  String journalPathFor(String projectRelativeRoot, String sessionId) {
    return '$projectRelativeRoot/.codingagent/sessions/$sessionId.jsonl';
  }

  Future<void> append(String projectRelativeRoot, JournalEvent event) async {
    final path = journalPathFor(projectRelativeRoot, event.sessionId);
    final line = '${jsonEncode(event.toJson())}\n';
    var existing = '';
    if (await _backend.exists(path)) {
      existing = await _backend.readText(path);
    }
    await _backend.writeText(path, '$existing$line');
  }

  Future<List<JournalEvent>> readEvents(String path) async {
    if (!await _backend.exists(path)) return const [];
    final raw = await _backend.readText(path);
    final out = <JournalEvent>[];
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      try {
        out.add(
          JournalEvent.fromJson(jsonDecode(trimmed) as Map<String, dynamic>),
        );
      } catch (_) {}
    }
    return out;
  }

  Future<List<IncompleteRunSummary>> findIncompleteSessions(
    String projectRelativeRoot,
  ) async {
    final dir = '$projectRelativeRoot/.codingagent/sessions';
    if (!await _backend.exists(dir)) return const [];

    final entries = await _backend.listEntries(dir);
    final incomplete = <IncompleteRunSummary>[];

    for (final entry in entries) {
      if (entry.isDirectory || !entry.name.endsWith('.jsonl')) continue;
      final events = await readEvents(entry.relativePath);
      if (events.isEmpty) continue;
      final last = events.last;
      final isTerminal =
          last.type == JournalEventType.runCompleted ||
          last.type == JournalEventType.runCancelled ||
          last.type == JournalEventType.runFailed;
      if (!isTerminal) {
        incomplete.add(
          IncompleteRunSummary(
            sessionId: last.sessionId,
            projectName: last.projectName,
            lastStepIndex: last.stepIndex,
            lastSummary: last.summary,
            lastUpdatedAt: last.timestamp,
            journalPath: entry.relativePath,
          ),
        );
      }
    }
    incomplete.sort((a, b) => b.lastUpdatedAt.compareTo(a.lastUpdatedAt));
    return incomplete;
  }
}
