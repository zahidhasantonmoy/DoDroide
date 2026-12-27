import 'goal_models.dart';

/// Result of DAG validation performed by [Dispatcher].
class DagValidationResult {
  const DagValidationResult({
    required this.isValid,
    this.cyclePath = const [],
    this.implicitDepsAdded = const [],
  });

  final bool isValid;
  final List<String> cyclePath;
  final List<String> implicitDepsAdded;
}

/// Pure deterministic DAG scheduler and 4-queue owner (§3 & §5).
///
/// Zero AI calls. Handles:
/// - Dependency unlocking and cycle detection (explicit cycle path reported)
/// - Implicit serialization dependencies when `locked_files` intersect
/// - Critical-path priority ordering for `readyQ`
/// - `readyQ`, `approvalQ`, `retryQ`, and `Inbox` queue management
class Dispatcher {
  const Dispatcher();

  /// Normalizes a repo-relative path for consistent lock intersection checks.
  static String normalizePath(String raw) {
    var s = raw.trim().replaceAll('\\', '/');
    while (s.startsWith('./')) {
      s = s.substring(2);
    }
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    return s.toLowerCase();
  }

  /// Validates the DAG and injects implicit dependencies whenever two tasks
  /// with no ordering relation declare intersecting `locked_files` (§3).
  ({List<GoalTask> plan, DagValidationResult validation}) buildDag(
    List<GoalTask> inputPlan,
  ) {
    final byId = <String, GoalTask>{for (final t in inputPlan) t.id: t};

    // Detect cycles first on explicit deps.
    final cycle = _findCycle(byId);
    if (cycle.isNotEmpty) {
      return (
        plan: inputPlan,
        validation: DagValidationResult(isValid: false, cyclePath: cycle),
      );
    }

    // Add implicit deps for intersecting locked_files between unordered tasks.
    final implicitAdded = <String>[];
    final updated = List<GoalTask>.from(inputPlan);

    for (var i = 0; i < updated.length; i++) {
      final a = updated[i];
      if (a.lockedFiles.isEmpty) continue;
      final aFiles = a.lockedFiles.map(normalizePath).toSet();

      for (var j = i + 1; j < updated.length; j++) {
        final b = updated[j];
        if (b.lockedFiles.isEmpty) continue;
        final bFiles = b.lockedFiles.map(normalizePath).toSet();
        final overlap = aFiles.intersection(bFiles);
        if (overlap.isEmpty) continue;

        final aDependsOnB = _isReachable(byId, a.id, b.id);
        final bDependsOnA = _isReachable(byId, b.id, a.id);
        if (!aDependsOnB && !bDependsOnA) {
          final newDeps = [...b.deps, a.id];
          final patched = b.copyWith(deps: newDeps);
          updated[j] = patched;
          byId[b.id] = patched;
          implicitAdded.add(
            '${b.id} waits for ${a.id} (shared: ${overlap.join(', ')})',
          );
        }
      }
    }

    // Recompute ready state on unlocked pending tasks.
    final finalPlan = recomputeReadyTasks(updated);
    return (
      plan: finalPlan,
      validation: DagValidationResult(
        isValid: true,
        implicitDepsAdded: implicitAdded,
      ),
    );
  }

  /// Moves `pending` tasks whose dependencies are all `done` into `ready`.
  List<GoalTask> recomputeReadyTasks(List<GoalTask> plan) {
    final doneIds = plan
        .where((t) => t.status == GoalTaskStatus.done)
        .map((t) => t.id)
        .toSet();
    final knownIds = plan.map((t) => t.id).toSet();

    return plan.map((task) {
      if (task.status != GoalTaskStatus.pending) return task;
      final unmet = task.deps.where(
        (d) => knownIds.contains(d) && !doneIds.contains(d),
      );
      if (unmet.isEmpty) {
        return task.copyWith(status: GoalTaskStatus.ready);
      }
      return task;
    }).toList();
  }

  /// Builds the priority-ordered `readyQ` task IDs (§3):
  /// 1. Longest remaining downstream path (critical path) descending
  /// 2. User-pinned tasks first
  /// 3. Estimated duration descending
  List<String> buildReadyQueue(List<GoalTask> plan) {
    final ready = plan.where((t) => t.status == GoalTaskStatus.ready).toList();
    final remainingPath = _computeCriticalPathLengths(plan);

    ready.sort((a, b) {
      final pathCmp = (remainingPath[b.id] ?? 0).compareTo(
        remainingPath[a.id] ?? 0,
      );
      if (pathCmp != 0) return pathCmp;
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      final estCmp = b.estimatedMinutes.compareTo(a.estimatedMinutes);
      if (estCmp != 0) return estCmp;
      return a.id.compareTo(b.id);
    });

    return ready.map((t) => t.id).toList();
  }

  /// Releases any `retryQ` items whose exponential backoff elapsed.
  ({List<GoalTask> plan, List<GoalRetryItem> remainingRetry})
  promoteDueRetries(
    List<GoalTask> plan,
    List<GoalRetryItem> retryQueue, [
    DateTime? now,
  ]) {
    final current = now ?? DateTime.now();
    final dueIds = <String>{};
    final remaining = <GoalRetryItem>[];
    for (final item in retryQueue) {
      if (!item.nextRetryAt.isAfter(current)) {
        dueIds.add(item.taskId);
      } else {
        remaining.add(item);
      }
    }
    if (dueIds.isEmpty) {
      return (plan: plan, remainingRetry: retryQueue);
    }
    final nextPlan = plan.map((t) {
      if (dueIds.contains(t.id) &&
          (t.status == GoalTaskStatus.pending ||
              t.status == GoalTaskStatus.failed)) {
        return t.copyWith(
          status: GoalTaskStatus.ready,
          clearAssignedWorker: true,
        );
      }
      return t;
    }).toList();
    return (plan: nextPlan, remainingRetry: remaining);
  }

  /// Computes exponential backoff duration for retry attempt `n` (2s/8s/30s).
  static Duration backoffForAttempt(int attempt) => switch (attempt) {
    <= 1 => const Duration(seconds: 2),
    2 => const Duration(seconds: 8),
    _ => const Duration(seconds: 30),
  };

  /// Reconciles `queues.ready` against the current DAG plan.
  GoalRecord refreshQueues(GoalRecord record, [DateTime? now]) {
    final promoted = promoteDueRetries(record.plan, record.queues.retry, now);
    final updatedPlan = recomputeReadyTasks(promoted.plan);
    final readyIds = buildReadyQueue(updatedPlan);
    return record.copyWith(
      plan: updatedPlan,
      queues: record.queues.copyWith(
        ready: readyIds,
        retry: promoted.remainingRetry,
      ),
    );
  }

  /// Merges a Supervisor `revise_plan` while strictly preserving `done` tasks.
  List<GoalTask> mergeRevisedPlan(
    List<GoalTask> existing,
    List<GoalTask> proposed,
  ) {
    final doneTasks = existing
        .where((t) => t.status == GoalTaskStatus.done)
        .toList();
    final doneIds = doneTasks.map((t) => t.id).toSet();
    final keptNew = proposed.where((t) => !doneIds.contains(t.id)).toList();
    return recomputeReadyTasks([...doneTasks, ...keptNew]);
  }

  /// Returns `true` when all tasks in the DAG are `done`.
  bool allDone(List<GoalTask> plan) =>
      plan.isNotEmpty && plan.every((t) => t.status == GoalTaskStatus.done);

  /// Finds the next task ID eligible to run without conflicting with [activeFiles].
  String? pickNextAssignableTask({
    required GoalRecord record,
    required Set<String> lockedPaths,
  }) {
    final normalizedLocked = lockedPaths.map(normalizePath).toSet();
    for (final taskId in record.queues.ready) {
      final task = record.taskById(taskId);
      if (task == null || task.status != GoalTaskStatus.ready) continue;
      final taskFiles = task.lockedFiles.map(normalizePath).toSet();
      if (taskFiles.intersection(normalizedLocked).isEmpty) {
        return task.id;
      }
    }
    return null;
  }

  Map<String, int> _computeCriticalPathLengths(List<GoalTask> plan) {
    final dependents = <String, List<String>>{};
    final byId = <String, GoalTask>{for (final t in plan) t.id: t};
    for (final t in plan) {
      for (final d in t.deps) {
        dependents.putIfAbsent(d, () => []).add(t.id);
      }
    }

    final memo = <String, int>{};
    int depth(String id) {
      if (memo.containsKey(id)) return memo[id]!;
      final task = byId[id];
      if (task == null || task.status == GoalTaskStatus.done) return 0;
      var maxChild = 0;
      for (final child in dependents[id] ?? const <String>[]) {
        final d = depth(child);
        if (d > maxChild) maxChild = d;
      }
      final val = task.estimatedMinutes + maxChild;
      memo[id] = val;
      return val;
    }

    for (final t in plan) {
      depth(t.id);
    }
    return memo;
  }

  bool _isReachable(Map<String, GoalTask> byId, String from, String target) {
    final visited = <String>{};
    final stack = <String>[from];
    while (stack.isNotEmpty) {
      final curr = stack.removeLast();
      if (curr == target) return true;
      if (!visited.add(curr)) continue;
      final task = byId[curr];
      if (task == null) continue;
      stack.addAll(task.deps);
    }
    return false;
  }

  List<String> _findCycle(Map<String, GoalTask> byId) {
    // 0 = unvisited, 1 = visiting, 2 = visited
    final state = <String, int>{};
    final path = <String>[];

    List<String>? dfs(String id) {
      state[id] = 1;
      path.add(id);
      final task = byId[id];
      if (task != null) {
        for (final dep in task.deps) {
          if (!byId.containsKey(dep)) continue;
          final s = state[dep] ?? 0;
          if (s == 1) {
            final idx = path.indexOf(dep);
            return [...path.sublist(idx), dep];
          }
          if (s == 0) {
            final hit = dfs(dep);
            if (hit != null) return hit;
          }
        }
      }
      path.removeLast();
      state[id] = 2;
      return null;
    }

    for (final id in byId.keys) {
      if ((state[id] ?? 0) == 0) {
        final hit = dfs(id);
        if (hit != null) return hit;
      }
    }
    return const [];
  }
}
