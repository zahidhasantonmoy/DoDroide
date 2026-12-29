import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

enum DiffGateDecisionKind { apply, edit, reject, timeout }

@immutable
class DiffGateConfig {
  const DiffGateConfig({
    this.autopilotLineThreshold = 200,
    this.autoApplyTimeoutMinutes = 0, // 0 = disabled (default off)
  });

  final int autopilotLineThreshold;
  final int autoApplyTimeoutMinutes;

  DiffGateConfig copyWith({
    int? autopilotLineThreshold,
    int? autoApplyTimeoutMinutes,
  }) => DiffGateConfig(
    autopilotLineThreshold: (autopilotLineThreshold ?? this.autopilotLineThreshold).clamp(20, 2000),
    autoApplyTimeoutMinutes: (autoApplyTimeoutMinutes ?? this.autoApplyTimeoutMinutes).clamp(0, 60),
  );

  Map<String, dynamic> toJson() => {
    'autopilot_line_threshold': autopilotLineThreshold,
    'auto_apply_timeout_minutes': autoApplyTimeoutMinutes,
  };

  factory DiffGateConfig.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const DiffGateConfig();
    return DiffGateConfig(
      autopilotLineThreshold:
          ((json['autopilot_line_threshold'] as num?)?.toInt() ?? 200).clamp(
            20,
            2000,
          ),
      autoApplyTimeoutMinutes:
          ((json['auto_apply_timeout_minutes'] as num?)?.toInt() ?? 0).clamp(
            0,
            60,
          ),
    );
  }
}

@immutable
class DiffGateRequest {
  const DiffGateRequest({
    required this.id,
    required this.taskId,
    required this.filePath,
    required this.unifiedDiff,
    required this.addedLines,
    required this.removedLines,
    required this.whyNote,
    required this.riskScore,
    this.isDeletion = false,
    this.isBinary = false,
    this.isOutsideProject = false,
    this.isTier2 = false,
    required this.createdAt,
  });

  final String id;
  final String taskId;
  final String filePath;
  final String unifiedDiff;
  final int addedLines;
  final int removedLines;
  final String whyNote;
  final int riskScore;
  final bool isDeletion;
  final bool isBinary;
  final bool isOutsideProject;
  final bool isTier2;
  final DateTime createdAt;

  int get totalChangedLines => addedLines + removedLines;

  String get diffHash =>
      sha256.convert(utf8.encode(unifiedDiff)).toString().substring(0, 16);

  Map<String, dynamic> toJson() => {
    'id': id,
    'taskId': taskId,
    'filePath': filePath,
    'unifiedDiff': unifiedDiff,
    'addedLines': addedLines,
    'removedLines': removedLines,
    'whyNote': whyNote,
    'riskScore': riskScore,
    'isDeletion': isDeletion,
    'isBinary': isBinary,
    'isOutsideProject': isOutsideProject,
    'isTier2': isTier2,
    'diffHash': diffHash,
    'createdAt': createdAt.toIso8601String(),
  };
}

/// Evaluates whether a code edit must pause at a [DiffGate] review card (§B).
class DiffGateEvaluator {
  const DiffGateEvaluator({this.config = const DiffGateConfig()});

  final DiffGateConfig config;

  /// Returns whether the edit must be gated and why.
  ({bool shouldGate, String reason, bool isTier2}) evaluate({
    required bool isAutopilot,
    required int changedLines,
    bool isDeletion = false,
    bool isBinary = false,
    bool isOutsideProject = false,
    bool hasUnsavedUserBuffer = false,
    int riskScore = 0,
    int highRiskThreshold = 60,
  }) {
    // Agent vs human rule (Feature B): never silently clobber unsaved user edits.
    if (hasUnsavedUserBuffer) {
      return (
        shouldGate: true,
        reason: 'You have unsaved changes on this file — explicit confirmation required',
        isTier2: false,
      );
    }

    // Tier-2 hard stop conditions always gate.
    if (isDeletion || isOutsideProject) {
      return (
        shouldGate: true,
        reason: isOutsideProject
            ? 'Edit targets a path outside the project'
            : 'File deletion requires review & typed confirmation',
        isTier2: true,
      );
    }

    // Interactive edits are ALWAYS gated.
    if (!isAutopilot) {
      return (
        shouldGate: true,
        reason: 'Interactive edits always require DiffGate review',
        isTier2: false,
      );
    }

    // Autopilot edits gate only on high-risk triggers.
    if (isBinary) {
      return (
        shouldGate: true,
        reason: 'Binary file modification requires review',
        isTier2: false,
      );
    }
    if (changedLines > config.autopilotLineThreshold) {
      return (
        shouldGate: true,
        reason:
            'Diff size ($changedLines lines) exceeds threshold (${config.autopilotLineThreshold})',
        isTier2: false,
      );
    }
    if (riskScore >= highRiskThreshold) {
      return (
        shouldGate: true,
        reason: 'Risk score ($riskScore) flagged as high-risk',
        isTier2: false,
      );
    }

    return (
      shouldGate: false,
      reason: 'In-scope Autopilot edit auto-applied',
      isTier2: false,
    );
  }

  /// Timeout auto-apply is ONLY allowed when enabled, below threshold, and non-Tier-2.
  bool canAutoApplyOnTimeout(DiffGateRequest req) {
    if (config.autoApplyTimeoutMinutes <= 0) return false;
    if (req.isTier2 || req.isDeletion || req.isOutsideProject || req.isBinary) {
      return false;
    }
    return req.totalChangedLines <= config.autopilotLineThreshold;
  }

  /// Builds the agent repair directive attached when the user rejects a diff.
  static String buildRejectionDirective(
    DiffGateRequest req, {
    String? userNote,
  }) {
    final trimmedNote = userNote?.trim() ?? '';
    return [
      'DIFF REJECTED (${req.filePath}, +${req.addedLines} -${req.removedLines}, hash=${req.diffHash}).',
      if (trimmedNote.isNotEmpty) 'User feedback: $trimmedNote',
      'Try another approach without repeating this exact patch:',
      req.unifiedDiff,
    ].join('\n');
  }

  /// Builds an audit.jsonl payload for every gate decision.
  static Map<String, dynamic> buildAuditEntry({
    required DiffGateRequest req,
    required DiffGateDecisionKind decision,
    String originDevice = 'phone',
  }) => {
    'ts': DateTime.now().toIso8601String(),
    'type': 'diffgate',
    'task_id': req.taskId,
    'file_path': req.filePath,
    'diff_hash': req.diffHash,
    'decision': decision.name,
    'added': req.addedLines,
    'removed': req.removedLines,
    'origin_device': originDevice,
  };
}
