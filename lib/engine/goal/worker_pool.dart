import 'dart:async';
import 'goal_models.dart';
import 'locker.dart';

/// Output returned by a single Worker task execution.
class WorkerTaskOutput {
  const WorkerTaskOutput({
    required this.taskId,
    required this.workerId,
    required this.branch,
    required this.success,
    required this.summary,
    this.diffText = '',
    this.verifyOutput = '',
    this.filesModified = const [],
    this.journalBullets = const [],
    this.tokensUsed = 0,
    this.stepsDone = 0,
    this.error,
  });

  final String taskId;
  final String workerId;
  final String branch;
  final bool success;
  final String summary;
  final String diffText;
  final String verifyOutput;
  final List<String> filesModified;
  final List<String> journalBullets;
  final int tokensUsed;
  final int stepsDone;
  final String? error;
}

/// Callback executed by a Worker slot to perform one task in a fresh session.
typedef WorkerTaskRunner =
    Future<WorkerTaskOutput> Function({
      required String workerId,
      required String branch,
      required GoalTask task,
      required String handoffPacket,
      required void Function(int step, String activity) onStep,
      required String? Function() pollInboxInjection,
      required bool Function() isPausedOrCancelled,
    });

/// Manages the parallel Worker pool (`W1`..`W3`) with Locker isolation and
/// thermal / battery governor throttling (§3).
class WorkerPool {
  WorkerPool({
    required this.goalId,
    required this.locker,
    required this.maxWorkers,
    required this.runner,
    this.onStateChange,
  }) : assert(maxWorkers >= 1 && maxWorkers <= 3) {
    for (var i = 1; i <= 3; i++) {
      final id = 'W$i';
      _workers[id] = GoalWorkerState(
        id: id,
        branch: 'goal/$goalId/w$i',
        status: GoalWorkerStatus.idle,
      );
    }
  }

  final String goalId;
  final Locker locker;
  final int maxWorkers;
  final WorkerTaskRunner runner;
  final void Function(List<GoalWorkerState> workers)? onStateChange;

  final Map<String, GoalWorkerState> _workers = {};
  final Map<String, List<String>> _pendingInjections = {};
  bool _thermalThrottled = false;
  bool _paused = false;
  bool _cancelled = false;

  /// Effective worker cap factoring in the thermal/battery governor (§3).
  int get effectiveMaxWorkers => _thermalThrottled ? 1 : maxWorkers;

  bool get isThermalThrottled => _thermalThrottled;

  List<GoalWorkerState> get workerSnapshots =>
      _workers.values.take(maxWorkers).toList(growable: false);

  List<GoalWorkerState> get idleWorkers => workerSnapshots
      .where((w) => w.status == GoalWorkerStatus.idle)
      .toList(growable: false);

  int get busyCount => workerSnapshots
      .where((w) => w.status == GoalWorkerStatus.busy)
      .length;

  void setThermalThrottled(bool throttled) {
    _thermalThrottled = throttled;
  }

  void pauseAll() {
    _paused = true;
    for (final id in _workers.keys.toList()) {
      final w = _workers[id]!;
      if (w.status == GoalWorkerStatus.busy) {
        _workers[id] = w.copyWith(status: GoalWorkerStatus.paused);
      }
    }
    _emit();
  }

  void resumeAll() {
    _paused = false;
    for (final id in _workers.keys.toList()) {
      final w = _workers[id]!;
      if (w.status == GoalWorkerStatus.paused) {
        _workers[id] = w.copyWith(status: GoalWorkerStatus.idle);
      }
    }
    _emit();
  }

  void cancelAll() {
    _cancelled = true;
    _paused = true;
    locker.releaseAll();
    for (final id in _workers.keys.toList()) {
      _workers[id] = _workers[id]!.copyWith(
        status: GoalWorkerStatus.idle,
        clearCurrentTask: true,
      );
    }
    _emit();
  }

  /// Queues a `current_task` Inbox message for step-boundary injection (§6).
  void injectForWorker(String workerId, String formattedInstruction) {
    _pendingInjections.putIfAbsent(workerId, () => []).add(formattedInstruction);
  }

  String? _pollInjection(String workerId) {
    final q = _pendingInjections[workerId];
    if (q == null || q.isEmpty) return null;
    return q.removeAt(0);
  }

  /// Attempts to assign [task] to an idle worker slot while respecting
  /// [effectiveMaxWorkers] and [Locker] file locks. Returns `null` if no slot
  /// is free or a required file is locked.
  Future<WorkerTaskOutput>? dispatch({
    required GoalTask task,
    required String handoffPacket,
  }) {
    if (_paused || _cancelled) return null;
    if (busyCount >= effectiveMaxWorkers) return null;
    final idle = idleWorkers;
    if (idle.isEmpty) return null;

    final worker = idle.first;
    final acquired = locker.tryAcquireAll(
      workerId: worker.id,
      taskId: task.id,
      paths: task.lockedFiles,
    );
    if (!acquired) return null;

    _workers[worker.id] = worker.copyWith(
      status: GoalWorkerStatus.busy,
      currentTask: task.id,
      stepsDone: task.stepsDone,
      lastActivity: 'Starting ${task.id}',
    );
    _emit();

    return _runSlot(worker, task, handoffPacket);
  }

  Future<WorkerTaskOutput> _runSlot(
    GoalWorkerState worker,
    GoalTask task,
    String handoffPacket,
  ) async {
    try {
      final output = await runner(
        workerId: worker.id,
        branch: worker.branch,
        task: task,
        handoffPacket: handoffPacket,
        onStep: (step, activity) {
          final current = _workers[worker.id]!;
          _workers[worker.id] = current.copyWith(
            stepsDone: step,
            lastActivity: activity,
          );
          _emit();
        },
        pollInboxInjection: () => _pollInjection(worker.id),
        isPausedOrCancelled: () => _paused || _cancelled,
      );
      final latest = _workers[worker.id]!;
      _workers[worker.id] = latest.copyWith(
        status: GoalWorkerStatus.idle,
        clearCurrentTask: true,
        tokensUsed: latest.tokensUsed + output.tokensUsed,
        stepsDone: output.stepsDone,
        lastActivity: output.success
            ? 'Finished ${task.id}'
            : 'Failed ${task.id}',
      );
      _emit();
      return output;
    } catch (e) {
      locker.releaseForWorker(worker.id);
      final latest = _workers[worker.id]!;
      _workers[worker.id] = latest.copyWith(
        status: GoalWorkerStatus.idle,
        clearCurrentTask: true,
        lastActivity: 'Error on ${task.id}: $e',
      );
      _emit();
      return WorkerTaskOutput(
        taskId: task.id,
        workerId: worker.id,
        branch: worker.branch,
        success: false,
        summary: 'Worker crashed: $e',
        error: e.toString(),
      );
    }
  }

  void _emit() {
    onStateChange?.call(workerSnapshots);
  }
}
