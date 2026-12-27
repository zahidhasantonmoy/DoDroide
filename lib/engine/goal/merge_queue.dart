import 'dart:async';
import '../../core/security/secret_guard.dart';
import 'locker.dart';

/// Input describing a finished Worker branch awaiting sequential merge (§3 & §11.2).
class MergeRequest {
  const MergeRequest({
    required this.goalId,
    required this.taskId,
    required this.workerId,
    required this.branch,
    required this.baseBranch,
    this.verifyCmd,
    this.diffText = '',
  });

  final String goalId;
  final String taskId;
  final String workerId;
  final String branch;
  final String baseBranch;
  final String? verifyCmd;
  final String diffText;
}

/// Mechanical outcome of the Merge Queue (§3 & §11.2).
class MergeResult {
  const MergeResult({
    required this.merged,
    required this.rebaseClean,
    required this.verifyGreen,
    required this.secretGuardClean,
    this.conflictFiles = const [],
    this.failureReason,
    this.verifyOutput = '',
  });

  final bool merged;
  final bool rebaseClean;
  final bool verifyGreen;
  final bool secretGuardClean;
  final List<String> conflictFiles;
  final String? failureReason;
  final String verifyOutput;
}

/// Abstract shell/git operations so [MergeQueue] works with real git repos,
/// non-git projects, and deterministic unit tests.
abstract class MergeExecutor {
  Future<bool> isGitRepo();
  Future<({bool clean, List<String> conflictFiles})> rebaseOntoBase({
    required String branch,
    required String baseBranch,
  });
  Future<({int exitCode, String output})> runVerify(String command);
  Future<bool> mergeToBase({
    required String branch,
    required String baseBranch,
  });
}

/// Strictly sequential Merge Queue (§3).
///
/// Guarantees worker branches never merge concurrently:
/// 1. SecretGuard scan over diff (Tier-2 stop if hit)
/// 2. Rebase onto base branch (if git repo)
/// 3. Run verify command
/// 4. Merge to base branch and release Locker file locks (never `git push`)
///
/// Conflicts or failing verify return `merged: false` so the Dispatcher turns
/// the branch into a repair task for that Worker.
class MergeQueue {
  MergeQueue({
    required this.locker,
    required this.executor,
    SecretGuard? secretGuard,
    this.onLog,
  }) : secretGuard = secretGuard ?? SecretGuard();

  final Locker locker;
  final MergeExecutor executor;
  final SecretGuard secretGuard;
  final void Function(String line)? onLog;

  Future<void> _chain = Future.value();
  int _pendingCount = 0;

  int get pendingCount => _pendingCount;

  /// Enqueues [request] and awaits its sequential completion.
  Future<MergeResult> enqueue(MergeRequest request) {
    _pendingCount++;
    final completer = Completer<MergeResult>();
    _chain = _chain.then((_) async {
      try {
        final result = await _process(request);
        completer.complete(result);
      } catch (e) {
        completer.complete(
          MergeResult(
            merged: false,
            rebaseClean: false,
            verifyGreen: false,
            secretGuardClean: true,
            failureReason: 'Merge error: $e',
          ),
        );
      } finally {
        _pendingCount--;
      }
    });
    return completer.future;
  }

  Future<MergeResult> _process(MergeRequest req) async {
    onLog?.call('merge: processing ${req.taskId} (${req.branch} -> ${req.baseBranch})');

    // Merge checklist item: no Tier-2 secret hits in the diff.
    final findings = secretGuard.scan(req.diffText);
    if (findings.isNotEmpty) {
      locker.releaseForWorker(req.workerId);
      final labels = findings.map((f) => f.label).toSet().join(', ');
      onLog?.call('merge: secret-guard blocked ${req.taskId}: $labels');
      return MergeResult(
        merged: false,
        rebaseClean: true,
        verifyGreen: false,
        secretGuardClean: false,
        failureReason: 'Tier-2 secret guard hit in diff: $labels',
      );
    }

    final isGit = await executor.isGitRepo();
    if (isGit) {
      final rebase = await executor.rebaseOntoBase(
        branch: req.branch,
        baseBranch: req.baseBranch,
      );
      if (!rebase.clean) {
        locker.releaseForWorker(req.workerId);
        onLog?.call(
          'merge: rebase conflict for ${req.taskId}: ${rebase.conflictFiles.join(', ')}',
        );
        return MergeResult(
          merged: false,
          rebaseClean: false,
          verifyGreen: false,
          secretGuardClean: true,
          conflictFiles: rebase.conflictFiles,
          failureReason:
              'Rebase conflict in: ${rebase.conflictFiles.join(', ')}',
        );
      }
    }

    // Run verify command on merged/current state.
    var verifyOutput = '';
    if (req.verifyCmd != null && req.verifyCmd!.trim().isNotEmpty) {
      final res = await executor.runVerify(req.verifyCmd!);
      verifyOutput = res.output;
      if (res.exitCode != 0) {
        locker.releaseForWorker(req.workerId);
        onLog?.call('merge: verify failed (exit ${res.exitCode}) for ${req.taskId}');
        return MergeResult(
          merged: false,
          rebaseClean: true,
          verifyGreen: false,
          secretGuardClean: true,
          verifyOutput: verifyOutput,
          failureReason: 'Verify command failed with exit ${res.exitCode}',
        );
      }
    }

    if (isGit) {
      final merged = await executor.mergeToBase(
        branch: req.branch,
        baseBranch: req.baseBranch,
      );
      if (!merged) {
        locker.releaseForWorker(req.workerId);
        return MergeResult(
          merged: false,
          rebaseClean: true,
          verifyGreen: true,
          secretGuardClean: true,
          verifyOutput: verifyOutput,
          failureReason: 'Failed to merge ${req.branch} into ${req.baseBranch}',
        );
      }
    }

    // All checks green -> release locks.
    locker.releaseForWorker(req.workerId);
    onLog?.call('merge: ${req.taskId} merged cleanly into ${req.baseBranch}');
    return MergeResult(
      merged: true,
      rebaseClean: true,
      verifyGreen: true,
      secretGuardClean: true,
      verifyOutput: verifyOutput,
    );
  }
}
