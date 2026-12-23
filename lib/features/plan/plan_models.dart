import 'dart:convert';
import 'package:flutter/foundation.dart';

enum PlanPhaseStatus { pending, running, passed, failed, skipped }

@immutable
class PlanTask {
  const PlanTask({required this.id, required this.title, this.done = false});

  final String id;
  final String title;
  final bool done;

  PlanTask copyWith({bool? done}) =>
      PlanTask(id: id, title: title, done: done ?? this.done);

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'done': done};

  factory PlanTask.fromJson(Map<String, dynamic> map) => PlanTask(
    id: (map['id'] as String?) ?? 't',
    title: (map['title'] as String?) ?? '',
    done: (map['done'] as bool?) ?? false,
  );
}

@immutable
class PlanPhase {
  const PlanPhase({
    required this.id,
    required this.title,
    required this.tasks,
    required this.verification,
    this.status = PlanPhaseStatus.pending,
    this.report,
  });

  final String id;
  final String title;
  final List<PlanTask> tasks;
  final String verification;
  final PlanPhaseStatus status;
  final String? report;

  PlanPhase copyWith({
    List<PlanTask>? tasks,
    PlanPhaseStatus? status,
    String? report,
    bool clearReport = false,
  }) => PlanPhase(
    id: id,
    title: title,
    tasks: tasks ?? this.tasks,
    verification: verification,
    status: status ?? this.status,
    report: clearReport ? null : (report ?? this.report),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'tasks': tasks.map((t) => t.toJson()).toList(),
    'verification': verification,
    'status': status.name,
    if (report != null) 'report': report,
  };

  factory PlanPhase.fromJson(Map<String, dynamic> map) {
    final statusName = (map['status'] as String?) ?? 'pending';
    return PlanPhase(
      id: (map['id'] as String?) ?? 'phase',
      title: (map['title'] as String?) ?? 'Phase',
      tasks: ((map['tasks'] as List<dynamic>?) ?? const [])
          .whereType<Map>()
          .map((e) => PlanTask.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      verification: (map['verification'] as String?) ?? 'Verify build & tests',
      status: PlanPhaseStatus.values.firstWhere(
        (s) => s.name == statusName,
        orElse: () => PlanPhaseStatus.pending,
      ),
      report: map['report'] as String?,
    );
  }
}

@immutable
class PlanArtifact {
  const PlanArtifact({
    required this.id,
    required this.title,
    required this.phases,
    this.currentPhaseIndex = 0,
    this.isBuilding = false,
    this.isPaused = false,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final List<PlanPhase> phases;
  final int currentPhaseIndex;
  final bool isBuilding;
  final bool isPaused;
  final DateTime updatedAt;

  bool get isComplete =>
      phases.isNotEmpty &&
      phases.every(
        (p) =>
            p.status == PlanPhaseStatus.passed ||
            p.status == PlanPhaseStatus.skipped,
      );

  PlanPhase? get failedPhase {
    for (final p in phases) {
      if (p.status == PlanPhaseStatus.failed) return p;
    }
    return null;
  }

  PlanArtifact copyWith({
    String? title,
    List<PlanPhase>? phases,
    int? currentPhaseIndex,
    bool? isBuilding,
    bool? isPaused,
    DateTime? updatedAt,
  }) => PlanArtifact(
    id: id,
    title: title ?? this.title,
    phases: phases ?? this.phases,
    currentPhaseIndex: currentPhaseIndex ?? this.currentPhaseIndex,
    isBuilding: isBuilding ?? this.isBuilding,
    isPaused: isPaused ?? this.isPaused,
    updatedAt: updatedAt ?? DateTime.now(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'phases': phases.map((p) => p.toJson()).toList(),
    'currentPhaseIndex': currentPhaseIndex,
    'isBuilding': isBuilding,
    'isPaused': isPaused,
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory PlanArtifact.fromJson(Map<String, dynamic> map) => PlanArtifact(
    id: (map['id'] as String?) ?? 'plan_default',
    title: (map['title'] as String?) ?? 'Implementation Plan',
    phases: ((map['phases'] as List<dynamic>?) ?? const [])
        .whereType<Map>()
        .map((e) => PlanPhase.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    currentPhaseIndex: (map['currentPhaseIndex'] as int?) ?? 0,
    isBuilding: (map['isBuilding'] as bool?) ?? false,
    isPaused: (map['isPaused'] as bool?) ?? false,
    updatedAt:
        DateTime.tryParse((map['updatedAt'] as String?) ?? '') ??
        DateTime.now(),
  );

  /// Extracts a structured `PlanArtifact` from a fenced ` ```dodroide-plan ` JSON block.
  static PlanArtifact? parseFromAssistantText(String text) {
    final re = RegExp(r'```dodroide-plan\s*([\s\S]*?)```', multiLine: true);
    final match = re.firstMatch(text);
    if (match == null) return null;
    try {
      final decoded =
          jsonDecode(match.group(1)!.trim()) as Map<String, dynamic>;
      final artifact = PlanArtifact.fromJson({
        'id': 'plan_${DateTime.now().millisecondsSinceEpoch}',
        ...decoded,
      });
      return artifact.phases.isEmpty ? null : artifact;
    } catch (_) {
      return null;
    }
  }
}
