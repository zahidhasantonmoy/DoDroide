import 'dispatcher.dart';

/// Represents an active write lock held on a repo-relative file path (§3).
class FileLockEntry {
  const FileLockEntry({
    required this.path,
    required this.workerId,
    required this.taskId,
    required this.acquiredAt,
  });

  final String path;
  final String workerId;
  final String taskId;
  final DateTime acquiredAt;
}

/// Manages per-file write locks so parallel Workers never race on the same file (§3).
class Locker {
  final Map<String, FileLockEntry> _locks = {};

  /// Snapshot of all currently held repo-relative file locks.
  Map<String, FileLockEntry> get activeLocks => Map.unmodifiable(_locks);

  /// Set of all locked normalized paths.
  Set<String> get lockedPaths => _locks.keys.toSet();

  /// Returns conflicting paths owned by a different worker.
  List<String> conflictsFor(String workerId, Iterable<String> paths) {
    final conflicts = <String>[];
    for (final raw in paths) {
      final norm = Dispatcher.normalizePath(raw);
      final holder = _locks[norm];
      if (holder != null && holder.workerId != workerId) {
        conflicts.add(norm);
      }
    }
    return conflicts;
  }

  /// Atomically acquires all [paths] for [workerId]/[taskId].
  /// Returns `false` (acquiring none) if any path is held by another worker.
  bool tryAcquireAll({
    required String workerId,
    required String taskId,
    required Iterable<String> paths,
  }) {
    final normalized = paths
        .map(Dispatcher.normalizePath)
        .where((p) => p.isNotEmpty)
        .toSet();
    if (conflictsFor(workerId, normalized).isNotEmpty) {
      return false;
    }
    final now = DateTime.now();
    for (final path in normalized) {
      _locks[path] = FileLockEntry(
        path: path,
        workerId: workerId,
        taskId: taskId,
        acquiredAt: now,
      );
    }
    return true;
  }

  /// Releases all locks held by [workerId].
  List<String> releaseForWorker(String workerId) {
    final released = <String>[];
    _locks.removeWhere((path, entry) {
      if (entry.workerId == workerId) {
        released.add(path);
        return true;
      }
      return false;
    });
    return released;
  }

  /// Releases all locks held by [taskId].
  List<String> releaseForTask(String taskId) {
    final released = <String>[];
    _locks.removeWhere((path, entry) {
      if (entry.taskId == taskId) {
        released.add(path);
        return true;
      }
      return false;
    });
    return released;
  }

  /// Releases every lock (used on goal completion/abort).
  void releaseAll() => _locks.clear();
}
