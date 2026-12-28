import 'package:flutter/foundation.dart';

/// Thresholds for **Watchdog** hang detection (§2).
@immutable
class WatchdogConfig {
  const WatchdogConfig({
    this.maxToolCallDuration = const Duration(minutes: 5),
    this.maxNoFirstTokenDuration = const Duration(minutes: 3),
    this.maxSilenceDuration = const Duration(minutes: 2),
    this.maxAutoRestarts = 2,
  });

  final Duration maxToolCallDuration;
  final Duration maxNoFirstTokenDuration;
  final Duration maxSilenceDuration;
  final int maxAutoRestarts;
}

@immutable
class WorkerHeartbeat {
  const WorkerHeartbeat({
    required this.workerId,
    required this.taskId,
    required this.lastHeartbeat,
    this.activeTool,
    this.toolStartedAt,
    this.activeModelCallId,
    this.modelStartedAt,
    this.receivedFirstToken = false,
    this.inFlightFileWrite = false,
    this.partialOutput = '',
  });

  final String workerId;
  final String taskId;
  final DateTime lastHeartbeat;
  final String? activeTool;
  final DateTime? toolStartedAt;
  final String? activeModelCallId;
  final DateTime? modelStartedAt;
  final bool receivedFirstToken;
  final bool inFlightFileWrite;
  final String partialOutput;
}

/// Diagnostic snapshot saved on every hang event or crash (§2).
@immutable
class DiagnosticSnapshot {
  const DiagnosticSnapshot({
    required this.ts,
    required this.workerId,
    required this.taskId,
    required this.reason,
    this.lastTool,
    this.lastModelCallId,
    this.partialOutput = '',
    this.restartAttempt = 0,
    this.blockedAfterExhaustion = false,
  });

  final DateTime ts;
  final String workerId;
  final String taskId;
  final String reason;
  final String? lastTool;
  final String? lastModelCallId;
  final String partialOutput;
  final int restartAttempt;
  final bool blockedAfterExhaustion;

  String toRecoveryNote() =>
      'WATCHDOG RECOVERY (attempt $restartAttempt): Previous run hung ($reason). '
      'Last tool: ${lastTool ?? "none"}. Try a different approach.';

  Map<String, dynamic> toJson() => {
    'ts': ts.toIso8601String(),
    'worker_id': workerId,
    'task_id': taskId,
    'reason': reason,
    if (lastTool != null) 'last_tool': lastTool,
    if (lastModelCallId != null) 'last_model_call_id': lastModelCallId,
    'partial_output': partialOutput,
    'restart_attempt': restartAttempt,
    'blocked_after_exhaustion': blockedAfterExhaustion,
  };
}

/// Global uncaught exception ring buffer feeding `Settings → Diagnostics`.
class CrashRecorder {
  CrashRecorder({this.maxEntries = 50});

  final int maxEntries;
  final List<Map<String, dynamic>> _entries = [];

  List<Map<String, dynamic>> get entries => List.unmodifiable(_entries);

  void record(Object error, StackTrace? stack) {
    _entries.insert(0, {
      'ts': DateTime.now().toIso8601String(),
      'error': error.toString(),
      'stack': stack?.toString() ?? '',
    });
    if (_entries.length > maxEntries) {
      _entries.removeRange(maxEntries, _entries.length);
    }
  }
}

/// Monitors worker heartbeats, detects hangs, finishes in-flight file writes
/// before cancelling, and limits auto-restarts to 2 per task (§2).
class WorkerWatchdog {
  WorkerWatchdog({
    this.config = const WatchdogConfig(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final WatchdogConfig config;
  final DateTime Function() _clock;

  final Map<String, WorkerHeartbeat> _heartbeats = {};
  final Map<String, int> _restartCounts = {};
  final List<DiagnosticSnapshot> _events = [];

  List<DiagnosticSnapshot> get events => List.unmodifiable(_events);
  bool get hasRecoveries => _events.isNotEmpty;
  int restartCountFor(String taskId) => _restartCounts[taskId] ?? 0;

  void recordHeartbeat(
    String workerId, {
    required String taskId,
    String? activeTool,
    bool toolStarting = false,
    bool toolFinished = false,
    String? activeModelCallId,
    bool modelStarting = false,
    bool gotFirstToken = false,
    bool modelFinished = false,
    bool? inFlightFileWrite,
    String? partialOutput,
  }) {
    final now = _clock();
    final prev = _heartbeats[workerId];
    _heartbeats[workerId] = WorkerHeartbeat(
      workerId: workerId,
      taskId: taskId,
      lastHeartbeat: now,
      activeTool: toolFinished
          ? null
          : (toolStarting ? activeTool : prev?.activeTool),
      toolStartedAt: toolFinished
          ? null
          : (toolStarting ? now : prev?.toolStartedAt),
      activeModelCallId: modelFinished
          ? null
          : (modelStarting ? activeModelCallId : prev?.activeModelCallId),
      modelStartedAt: modelFinished
          ? null
          : (modelStarting ? now : prev?.modelStartedAt),
      receivedFirstToken: modelFinished
          ? false
          : (gotFirstToken || (prev?.receivedFirstToken ?? false)),
      inFlightFileWrite: inFlightFileWrite ?? prev?.inFlightFileWrite ?? false,
      partialOutput: partialOutput ?? prev?.partialOutput ?? '',
    );
  }

  void clearWorker(String workerId) => _heartbeats.remove(workerId);

  /// Scans all heartbeats and returns hang snapshots (deffers cancel if mid-write).
  List<({DiagnosticSnapshot snapshot, bool waitForFileWrite})> checkHangs() {
    final now = _clock();
    final hung = <({DiagnosticSnapshot snapshot, bool waitForFileWrite})>[];

    for (final hb in _heartbeats.values) {
      String? reason;
      if (hb.activeTool != null &&
          hb.toolStartedAt != null &&
          now.difference(hb.toolStartedAt!) > config.maxToolCallDuration) {
        reason = 'Tool "${hb.activeTool}" exceeded ${config.maxToolCallDuration.inMinutes}m';
      } else if (hb.activeModelCallId != null &&
          !hb.receivedFirstToken &&
          hb.modelStartedAt != null &&
          now.difference(hb.modelStartedAt!) > config.maxNoFirstTokenDuration) {
        reason = 'Model call "${hb.activeModelCallId}" no first token after ${config.maxNoFirstTokenDuration.inMinutes}m';
      } else if (now.difference(hb.lastHeartbeat) > config.maxSilenceDuration) {
        reason = 'No heartbeat for ${config.maxSilenceDuration.inMinutes}m';
      }

      if (reason != null) {
        final nextCount = (_restartCounts[hb.taskId] ?? 0) + 1;
        _restartCounts[hb.taskId] = nextCount;
        final exhausted = nextCount > config.maxAutoRestarts;
        final snap = DiagnosticSnapshot(
          ts: now,
          workerId: hb.workerId,
          taskId: hb.taskId,
          reason: reason,
          lastTool: hb.activeTool,
          lastModelCallId: hb.activeModelCallId,
          partialOutput: hb.partialOutput,
          restartAttempt: nextCount,
          blockedAfterExhaustion: exhausted,
        );
        _events.insert(0, snap);
        hung.add((snapshot: snap, waitForFileWrite: hb.inFlightFileWrite));
      }
    }
    return hung;
  }

  /// Debug helper to force a hang snapshot for testing (§2).
  DiagnosticSnapshot forceHangForTest({
    required String workerId,
    required String taskId,
    String reason = 'Forced debug hang',
  }) {
    final nextCount = (_restartCounts[taskId] ?? 0) + 1;
    _restartCounts[taskId] = nextCount;
    final snap = DiagnosticSnapshot(
      ts: _clock(),
      workerId: workerId,
      taskId: taskId,
      reason: reason,
      restartAttempt: nextCount,
      blockedAfterExhaustion: nextCount > config.maxAutoRestarts,
    );
    _events.insert(0, snap);
    return snap;
  }
}
