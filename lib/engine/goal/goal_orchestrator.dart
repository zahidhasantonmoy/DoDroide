import 'dart:async';
import 'auditor.dart';
import 'curator.dart';
import 'dispatcher.dart';
import 'goal_models.dart';
import 'goal_protocols.dart';
import 'goal_store.dart';
import 'inbox_classifier.dart';
import 'locker.dart';
import 'merge_queue.dart';
import 'role_model_router.dart';
import 'supervisor_role.dart';
import 'unattended_evaluator.dart';
import 'verifier_role.dart';
import 'worker_pool.dart';

/// Top-level Goal Mode (Autopilot) state machine (§2, §3, §6, §8, §9, §11, §18).
///
/// Coordinates pure-code orchestration (Dispatcher, Locker, Curator, Auditor,
/// InboxClassifier, MergeQueue) with the 3 AI roles (Supervisor, Worker pool,
/// Verifier). Enforces the core invariant: **the loop never exits silently** —
/// every non-running state carries an explicit status, reason, and Resume path.
class GoalOrchestrator {
  GoalOrchestrator({
    required this.store,
    required this.auditor,
    required this.supervisor,
    required this.verifier,
    required this.roleRouter,
    required this.mergeExecutor,
    required this.workerRunner,
    this.dispatcher = const Dispatcher(),
    this.inboxClassifier = const InboxClassifier(),
    UnattendedEvaluator? unattendedEvaluator,
    Curator? curator,
    this.onStateUpdated,
    this.onNotification,
  }) : unattendedEvaluator = unattendedEvaluator ?? UnattendedEvaluator(),
       _curatorOverride = curator;

  final GoalStore store;
  final Auditor auditor;
  final SupervisorRole supervisor;
  final VerifierRole verifier;
  final RoleModelRouter roleRouter;
  final MergeExecutor mergeExecutor;
  final WorkerTaskRunner workerRunner;
  final Dispatcher dispatcher;
  final InboxClassifier inboxClassifier;
  final UnattendedEvaluator unattendedEvaluator;
  final Curator? _curatorOverride;
  late final Curator curator =
      _curatorOverride ??
      Curator(
        onTruncation: (field, removed) {
          final gId = _currentGoalId;
          if (gId != null) {
            auditor.logTruncation(
              goalId: gId,
              field: field,
              removedChars: removed,
            );
          }
        },
      );
  final void Function(GoalRecord record)? onStateUpdated;
  final void Function(String title, String body, {bool highPriority})?
  onNotification;

  final Locker _locker = Locker();
  WorkerPool? _workerPool;
  MergeQueue? _mergeQueue;
  String? _currentGoalId;
  bool _pauseRequested = false;
  bool _stopRequested = false;
  bool _isOnline = true;
  int _batteryPct = 100;
  double _batteryTempC = 30.0;
  bool _thermalHigh = false;
  final Map<String, int> _directiveRepeatCount = {};
  final Map<String, Completer<bool>> _approvalWaiters = {};
  final List<String> _pendingScopeMessages = [];

  Locker get locker => _locker;

  /// Updates OS connectivity signal from `GoalService` (§8, Feature D).
  ///
  /// Uses a debounced stability delay (default 5s) before auto-resuming so
  /// flapping mobile connections never thrash active goals.
  Timer? _networkResumeTimer;

  Future<GoalRecord?> setConnectivity(
    bool online,
    GoalRecord current, {
    Duration stabilityDebounce = Duration.zero,
    void Function(GoalRecord resumed)? onAutoResumed,
  }) async {
    _isOnline = online;
    if (!online) {
      _networkResumeTimer?.cancel();
      _networkResumeTimer = null;
      if (current.status == GoalStatus.running) {
        _workerPool?.pauseAll();
        final paused = current
            .copyWith(
              status: GoalStatus.paused,
              statusReason: 'paused: network',
            )
            .appendHistory(GoalActor.dispatcher, 'note', 'paused: network');
        await _persist(paused);
        onNotification?.call(
          'Network lost — auto-resumes when back online',
          'Paused gracefully at step boundary; progress saved to journal.',
          highPriority: true,
        );
        return paused;
      }
      return null;
    }

    final isNetworkPaused =
        current.status == GoalStatus.paused &&
        ((current.statusReason?.contains('network') ?? false) ||
            (current.statusReason?.contains('No internet') ?? false));
    if (online && isNetworkPaused) {
      if (stabilityDebounce > Duration.zero) {
        _networkResumeTimer?.cancel();
        _networkResumeTimer = Timer(stabilityDebounce, () async {
          if (!_isOnline) return;
          _workerPool?.resumeAll();
          final resumed = current
              .copyWith(status: GoalStatus.running, clearStatusReason: true)
              .appendHistory(
                GoalActor.dispatcher,
                'note',
                'Back online (stable ${stabilityDebounce.inSeconds}s) — auto-resumed',
              );
          await _persist(resumed);
          onNotification?.call('Back online — resuming goal', 'Network stable.');
          onAutoResumed?.call(resumed);
        });
        return null;
      }
      _workerPool?.resumeAll();
      final resumed = current
          .copyWith(status: GoalStatus.running, clearStatusReason: true)
          .appendHistory(GoalActor.dispatcher, 'note', 'Online — auto-resumed');
      await _persist(resumed);
      onNotification?.call('Goal resumed', 'Internet restored.');
      return resumed;
    }
    return null;
  }

  /// Updates battery/thermal signals from `GoalService` (§3 Governor).
  Future<GoalRecord?> updateDeviceSignals({
    required GoalRecord current,
    int? batteryPct,
    double? batteryTempC,
    bool? thermalHigh,
  }) async {
    if (batteryPct != null) _batteryPct = batteryPct;
    if (batteryTempC != null) _batteryTempC = batteryTempC;
    if (thermalHigh != null) _thermalHigh = thermalHigh;

    final shouldThrottle = _thermalHigh || _batteryTempC > 40.0;
    _workerPool?.setThermalThrottled(shouldThrottle);

    var next = current;
    final effMax = shouldThrottle ? 1 : current.maxWorkers;
    if (next.effectiveMaxWorkers != effMax) {
      next = next
          .copyWith(effectiveMaxWorkers: effMax)
          .appendHistory(
            GoalActor.dispatcher,
            'note',
            shouldThrottle
                ? 'Governor throttled max_workers to 1 (temp ${_batteryTempC.toStringAsFixed(1)}°C)'
                : 'Governor restored max_workers to ${current.maxWorkers}',
          );
      await _persist(next);
    }

    if (current.pauseOnLowBattery &&
        _batteryPct < 15 &&
        current.status == GoalStatus.running) {
      _workerPool?.pauseAll();
      next = next
          .copyWith(
            status: GoalStatus.paused,
            statusReason: 'Low battery ($_batteryPct%)',
          )
          .appendHistory(
            GoalActor.dispatcher,
            'note',
            'Paused due to low battery ($_batteryPct%)',
          );
      await _persist(next);
      onNotification?.call(
        'Goal paused (low battery)',
        'Battery at $_batteryPct%. Resume after charging.',
        highPriority: true,
      );
    }
    return next;
  }

  /// Submits a mid-run user message into the Inbox (§6).
  Future<GoalRecord> submitInboxMessage({
    required GoalRecord current,
    required String message,
    bool urgent = false,
  }) async {
    final activeTasks = current.plan
        .where((t) => t.status == GoalTaskStatus.inProgress)
        .toList();
    final cls = inboxClassifier.classify(message, activeTasks: activeTasks);
    final item = GoalInboxItem(
      id: 'inb_${DateTime.now().microsecondsSinceEpoch}',
      message: message,
      classification: cls,
      createdAt: DateTime.now(),
      urgent: urgent,
      targetTaskId: activeTasks.isNotEmpty ? activeTasks.first.id : null,
    );

    var next = current.copyWith(
      queues: current.queues.copyWith(
        inbox: [...current.queues.inbox, item],
      ),
    );

    if (urgent) {
      _workerPool?.pauseAll();
    }

    switch (cls) {
      case InboxMessageClass.control:
        final verb = inboxClassifier.extractControlVerb(message);
        if (verb == 'stop' || verb == 'abort' || verb == 'cancel') {
          _stopRequested = true;
          _workerPool?.cancelAll();
          next = next.copyWith(
            status: GoalStatus.paused,
            statusReason: 'Stopped by user message',
          );
        } else if (verb == 'pause') {
          _pauseRequested = true;
          _workerPool?.pauseAll();
          next = next.copyWith(
            status: GoalStatus.paused,
            statusReason: 'Paused by user message',
          );
        } else if (verb == 'resume') {
          _pauseRequested = false;
          _workerPool?.resumeAll();
          next = next.copyWith(
            status: GoalStatus.running,
            clearStatusReason: true,
          );
        }
        next = _markInboxRouted(next, item.id);
        break;
      case InboxMessageClass.currentTask:
        final targetWorker =
            activeTasks.isNotEmpty ? activeTasks.first.assignedWorker : null;
        if (targetWorker != null) {
          _workerPool?.injectForWorker(
            targetWorker,
            InboxClassifier.formatWorkerInjection(message),
          );
        }
        next = _markInboxRouted(next, item.id);
        break;
      case InboxMessageClass.scope:
        _pendingScopeMessages.add(message);
        next = next.appendHistory(
          GoalActor.user,
          'note',
          'Scope update queued for Supervisor revise_plan: $message',
        );
        break;
      case InboxMessageClass.info:
        await store.appendJournal(
          current.id,
          actor: 'user',
          bullets: [message],
        );
        next = _markInboxRouted(next, item.id);
        break;
    }

    if (urgent && !_pauseRequested && !_stopRequested) {
      _workerPool?.resumeAll();
    }

    next = next.appendHistory(
      GoalActor.user,
      'note',
      'Inbox [${cls.name}${urgent ? ', urgent' : ''}]: $message',
    );
    await _persist(next);
    return next;
  }

  /// Resolves a pending approvalQ item (Approve / Deny / Approve all similar).
  Future<GoalRecord> resolveApproval({
    required GoalRecord current,
    required String approvalId,
    required bool approved,
    bool allowSimilar = false,
  }) async {
    GoalApprovalItem? target;
    final updatedQueue = current.queues.approval.map((a) {
      if (a.id == approvalId) {
        target = a.copyWith(
          decision: approved
              ? (allowSimilar ? 'allow_similar' : 'approved')
              : 'denied',
          decidedAt: DateTime.now(),
        );
        return target!;
      }
      return a;
    }).toList();

    var unattended = current.unattended;
    if (approved &&
        allowSimilar &&
        target != null &&
        target!.tier == ApprovalTier.tier1Allowlisted) {
      final pat = UnattendedEvaluator.suggestSimilarPattern(
        target!.commandOrPath,
      );
      if (!unattended.allowlist.contains(pat)) {
        unattended = unattended.copyWith(
          allowlist: [...unattended.allowlist, pat],
        );
      }
    }

    final waiter = _approvalWaiters.remove(approvalId);
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete(approved);
    }

    final next = current
        .copyWith(
          queues: current.queues.copyWith(approval: updatedQueue),
          unattended: unattended,
        )
        .appendHistory(
          GoalActor.user,
          'decision',
          'Approval $approvalId: ${approved ? (allowSimilar ? 'allow_similar' : 'approved') : 'denied'}',
        );
    await _persist(next);
    return next;
  }

  /// Requests permission for a guarded action inside a Worker run (§9).
  Future<bool> checkOrRequestApproval({
    required GoalRecord current,
    required String taskId,
    required String workerId,
    required String toolName,
    required String commandOrPath,
    String? diffText,
    bool isOutsideProject = false,
  }) async {
    final decision = unattendedEvaluator.evaluate(
      toolName: toolName,
      commandOrPath: commandOrPath,
      config: current.unattended,
      diffText: diffText,
      isOutsideProject: isOutsideProject,
    );

    await auditor.logAudit(
      goalId: current.id,
      tier: decision.tier,
      command: commandOrPath,
      riskScore: decision.riskScore,
      ruleMatched: decision.ruleMatched,
      taskId: taskId,
      workerId: workerId,
      autoApproved: decision.autoApproved,
    );

    if (decision.autoApproved) return true;

    final approvalId = 'apr_${DateTime.now().microsecondsSinceEpoch}';
    final item = GoalApprovalItem(
      id: approvalId,
      taskId: taskId,
      actionKind: toolName,
      commandOrPath: commandOrPath,
      tier: decision.tier,
      riskScore: decision.riskScore,
      reason: decision.reason,
      requestedBy: workerId,
      createdAt: DateTime.now(),
      ruleMatched: decision.ruleMatched,
    );

    final waiter = Completer<bool>();
    _approvalWaiters[approvalId] = waiter;
    final next = current.copyWith(
      queues: current.queues.copyWith(
        approval: [...current.queues.approval, item],
      ),
    );
    await _persist(next);
    onNotification?.call(
      decision.tier == ApprovalTier.tier2HardStop
          ? 'Hard stop — approval required'
          : 'Approval needed ($workerId)',
      commandOrPath,
      highPriority: true,
    );
    return waiter.future;
  }

  void requestPause() {
    _pauseRequested = true;
    _workerPool?.pauseAll();
  }

  void requestStop() {
    _stopRequested = true;
    _workerPool?.cancelAll();
  }

  /// Creates and runs a Goal from planning through parallel execution,
  /// verification, sequential Merge Queue, and final goal checklist (§1–§18).
  Future<GoalRecord> runGoal({
    required GoalRecord initial,
    required String agentsMd,
    required String fileTreeSummary,
    required String readmeTail,
    Future<({int exitCode, String output})> Function()? fullSuiteRunner,
  }) async {
    _currentGoalId = initial.id;
    _pauseRequested = false;
    _stopRequested = false;
    _locker.releaseAll();

    _workerPool = WorkerPool(
      goalId: initial.id,
      locker: _locker,
      maxWorkers: initial.maxWorkers,
      runner: workerRunner,
    );
    _mergeQueue = MergeQueue(locker: _locker, executor: mergeExecutor);

    var record = initial.copyWith(
      status: GoalStatus.running,
      clearStatusReason: true,
      workers: _workerPool!.workerSnapshots,
    );
    await _persist(record);

    // 1. Planning (skip if resuming an existing plan).
    if (record.plan.isEmpty) {
      if (!_isOnline) {
        record = record.copyWith(
          status: GoalStatus.paused,
          statusReason: 'No internet — cannot plan goal',
        );
        await _persist(record);
        return record;
      }
      try {
        final planResult = await supervisor.planGoal(
          goal: record.goal,
          agentsMd: agentsMd,
          fileTreeSummary: fileTreeSummary,
          readmeTail: readmeTail,
          isCancelled: () => _stopRequested || _pauseRequested,
        );
        await auditor.logSupervisor(
          goalId: record.id,
          action: 'plan',
          rawOutput: planResult.rawOutput,
          ok: true,
        );
        final built = dispatcher.buildDag(planResult.value);
        if (!built.validation.isValid) {
          final cycle = built.validation.cyclePath.join(' -> ');
          record = record
              .copyWith(
                plan: planResult.value,
                status: GoalStatus.blocked,
                statusReason: 'DAG cycle detected: $cycle',
              )
              .appendHistory(
                GoalActor.dispatcher,
                'error',
                'Blocked: DAG cycle $cycle',
              );
          await _persist(record);
          onNotification?.call(
            'Goal blocked (DAG cycle)',
            cycle,
            highPriority: true,
          );
          return record;
        }
        record = record
            .copyWith(
              plan: built.plan,
              tokenUsed: record.tokenUsed + planResult.tokensUsed,
              tokensByRole: _addRoleTokens(
                record.tokensByRole,
                'supervisor',
                planResult.tokensUsed,
              ),
            )
            .appendHistory(
              GoalActor.supervisor,
              'decision',
              'Planned ${built.plan.length} tasks',
            );
        for (final note in built.validation.implicitDepsAdded) {
          record = record.appendHistory(GoalActor.dispatcher, 'lock', note);
        }
        record = dispatcher.refreshQueues(record);
        await _persist(record);
      } on SupervisorJsonBlockedException catch (e) {
        await auditor.logSupervisor(
          goalId: record.id,
          action: 'plan',
          rawOutput: e.rawOutput,
          ok: false,
        );
        record = record
            .copyWith(
              status: GoalStatus.blocked,
              statusReason: 'Supervisor returned invalid JSON 3 times',
            )
            .appendHistory(GoalActor.supervisor, 'error', e.toString());
        await _persist(record);
        onNotification?.call(
          'Goal blocked',
          'Supervisor returned invalid JSON 3 times.',
          highPriority: true,
        );
        return record;
      } catch (e) {
        record = record
            .copyWith(
              status: GoalStatus.paused,
              statusReason: 'Supervisor unavailable: $e',
            )
            .appendHistory(GoalActor.supervisor, 'error', '$e');
        await _persist(record);
        onNotification?.call(
          'Goal paused',
          'Supervisor unavailable: $e',
          highPriority: true,
        );
        return record;
      }
    }

    // 2. Main dispatch loop: parallel Workers -> Verifier -> Merge Queue -> Supervisor review.
    final deadline = record.createdAt.add(
      Duration(minutes: record.budget.deadlineMinutes),
    );
    final filesChangedSet = <String>{...record.filesChanged};

    while (record.status == GoalStatus.running) {
      if (_stopRequested || _pauseRequested) {
        record = record.copyWith(
          status: GoalStatus.paused,
          statusReason: _stopRequested ? 'Stopped by user' : 'Paused by user',
        );
        await _persist(record);
        return record;
      }

      if (DateTime.now().isAfter(deadline)) {
        record = record
            .copyWith(
              status: GoalStatus.paused,
              statusReason: 'Deadline reached (${record.budget.deadlineMinutes}m)',
            )
            .appendHistory(GoalActor.dispatcher, 'error', 'Deadline reached');
        await _persist(record);
        return record;
      }

      if (record.tokenUsed >= record.budget.tokenBudget) {
        record = record
            .copyWith(
              status: GoalStatus.paused,
              statusReason: 'Token budget exceeded (${record.tokenUsed}/${record.budget.tokenBudget})',
            )
            .appendHistory(
              GoalActor.dispatcher,
              'error',
              'Token budget exceeded',
            );
        await _persist(record);
        return record;
      }

      // Handle any queued Inbox scope revisions before dispatching new work.
      if (_pendingScopeMessages.isNotEmpty) {
        final msg = _pendingScopeMessages.removeAt(0);
        try {
          final rev = await supervisor.revisePlan(
            goal: record,
            scopeMessage: msg,
            isCancelled: () => _stopRequested || _pauseRequested,
          );
          if (rev.value.decision == SupervisorDecisionKind.revisePlan &&
              rev.value.updatedPlan != null) {
            final merged = dispatcher.mergeRevisedPlan(
              record.plan,
              rev.value.updatedPlan!,
            );
            record = record
                .copyWith(
                  plan: merged,
                  revisions: record.revisions + 1,
                  tokenUsed: record.tokenUsed + rev.tokensUsed,
                )
                .appendHistory(
                  GoalActor.supervisor,
                  'decision',
                  'Revised plan for scope change: $msg',
                );
          }
          record = dispatcher.refreshQueues(record);
          await _persist(record);
        } catch (_) {}
      }

      record = dispatcher.refreshQueues(record);

      if (dispatcher.allDone(record.plan)) {
        // 3. Final Goal Checklist (§11.3).
        final fullOut = fullSuiteRunner != null
            ? await fullSuiteRunner()
            : (exitCode: 0, output: 'No full suite command configured.');
        final journal = await store.readJournal(record.id);
        final finalVerdict = await verifier.verifyFinalGoal(
          goal: record.copyWith(filesChanged: filesChangedSet.toList()),
          fullDiffSummary: 'Files changed: ${filesChangedSet.join(', ')}',
          fullTestOutput: curator.compactVerifyOutput(fullOut.output),
          journalTail: curator.tailLines(
            journal,
            30,
            field: 'final_journal_tail',
          ),
          secretGuardClean: true,
        );
        await auditor.logVerifier(
          goalId: record.id,
          action: 'FINAL',
          rawOutput: finalVerdict.rawOutput,
          ok: finalVerdict.verdict.pass,
        );
        record = record
            .copyWith(
              status: finalVerdict.verdict.pass
                  ? GoalStatus.done
                  : GoalStatus.blocked,
              completedAt: finalVerdict.verdict.pass ? DateTime.now() : null,
              statusReason: finalVerdict.verdict.pass
                  ? null
                  : 'Final checklist failed: ${finalVerdict.verdict.adversarialNotes}',
              finalChecklist: finalVerdict.verdict,
              filesChanged: filesChangedSet.toList(),
              tokenUsed: record.tokenUsed + finalVerdict.tokensUsed,
              tokensByRole: _addRoleTokens(
                record.tokensByRole,
                'verifier',
                finalVerdict.tokensUsed,
              ),
            )
            .appendHistory(
              GoalActor.verifier,
              'decision',
              finalVerdict.verdict.pass
                  ? 'Goal reached — final checklist passed'
                  : 'Final checklist failed',
            );
        await _persist(record);
        if (finalVerdict.verdict.pass) {
          final mins = DateTime.now().difference(record.createdAt).inMinutes;
          onNotification?.call(
            'Goal reached — ${record.completedTaskCount}/${record.totalTaskCount} tasks, ${mins < 1 ? '<1' : mins} min',
            record.goal,
          );
        }
        return record;
      }

      // Dispatch up to effectiveMaxWorkers independent tasks in parallel.
      final inFlight = <({GoalTask task, Future<WorkerTaskOutput> future})>[];
      while (_workerPool!.busyCount < _workerPool!.effectiveMaxWorkers) {
        final nextId = dispatcher.pickNextAssignableTask(
          record: record,
          lockedPaths: _locker.lockedPaths,
        );
        if (nextId == null) break;
        final task = record.taskById(nextId)!;
        final journal = await store.readJournal(record.id);
        final handoff = curator.buildHandoffPacket(
          goal: record,
          task: task,
          journalContent: journal,
          contextLimitTokens: roleRouter.smallestContextLimit(
            GoalAiRole.worker,
          ),
        );
        final updatedTask = task.copyWith(
          status: GoalTaskStatus.inProgress,
          attempts: task.attempts + 1,
        );
        final fut = _workerPool!.dispatch(
          task: updatedTask,
          handoffPacket: handoff,
        );
        if (fut == null) break;
        final assignedWorker = _workerPool!.workerSnapshots
            .firstWhere((w) => w.currentTask == task.id)
            .id;
        record = _replaceTask(
          record,
          updatedTask.copyWith(assignedWorker: assignedWorker),
        ).copyWith(workers: _workerPool!.workerSnapshots);
        record = dispatcher.refreshQueues(record);
        await _persist(record);
        inFlight.add((task: updatedTask, future: fut));
      }

      if (inFlight.isEmpty) {
        final hasBlocked = record.plan.any(
          (t) =>
              t.status == GoalTaskStatus.blocked ||
              t.status == GoalTaskStatus.failed,
        );
        record = record.copyWith(
          status: hasBlocked ? GoalStatus.blocked : GoalStatus.paused,
          statusReason: hasBlocked
              ? 'No runnable tasks remaining — inspect blocked/failed tasks'
              : 'Waiting on locks or retry backoff',
        );
        await _persist(record);
        return record;
      }

      // Await the parallel batch of worker executions.
      final outputs = await Future.wait(inFlight.map((e) => e.future));

      // Verify & Merge each finished task (blind Verifier -> sequential Merge Queue).
      final batchResults = <Map<String, dynamic>>[];
      for (final out in outputs) {
        final task = record.taskById(out.taskId);
        if (task == null) continue;
        filesChangedSet.addAll(out.filesModified);
        if (out.journalBullets.isNotEmpty) {
          await store.appendJournal(
            record.id,
            actor: out.workerId,
            bullets: out.journalBullets.take(3).toList(),
          );
        }

        final journal = await store.readJournal(record.id);
        final compactedDiff = curator.compactDiff(out.diffText);
        final compactedVerify = curator.compactVerifyOutput(out.verifyOutput);
        final verifyRes = await verifier.verifyTask(
          task: task,
          diffText: compactedDiff,
          verifyOutput: compactedVerify,
          journalTail: curator.tailLines(journal, 30, field: 'journal_tail'),
        );
        await auditor.logVerifier(
          goalId: record.id,
          action: 'verify:${task.id}',
          rawOutput: verifyRes.rawOutput,
          ok: verifyRes.verdict.pass,
        );

        final mergeRes = await _mergeQueue!.enqueue(
          MergeRequest(
            goalId: record.id,
            taskId: task.id,
            workerId: out.workerId,
            branch: out.branch,
            baseBranch: record.baseBranch,
            verifyCmd: verifyRes.verdict.pass ? task.verifyCmd : null,
            diffText: out.diffText,
          ),
        );

        final updated = task.copyWith(
          status: GoalTaskStatus.inReview,
          workerSummary: curator.compactWorkerSummary(out.summary),
          verdict: verifyRes.verdict,
          stepsDone: out.stepsDone,
        );
        record = _replaceTask(record, updated).copyWith(
          tokenUsed:
              record.tokenUsed + out.tokensUsed + verifyRes.tokensUsed,
          tokensByRole: _addRoleTokens(
            _addRoleTokens(record.tokensByRole, 'worker', out.tokensUsed),
            'verifier',
            verifyRes.tokensUsed,
          ),
          filesChanged: filesChangedSet.toList(),
        );

        batchResults.add({
          'task_id': task.id,
          'title': task.title,
          'worker_summary': curator.compactWorkerSummary(out.summary),
          'diff': compactedDiff,
          'verify_output_tail': compactedVerify,
          'verifier_verdict': verifyRes.verdict.toJson(),
          'merged': mergeRes.merged,
          if (mergeRes.failureReason != null)
            'merge_failure': mergeRes.failureReason,
          'attempts': task.attempts,
          'max_retries': record.budget.maxRetries,
        });
      }

      // Supervisor review: batch if >=2 tasks finished together (§13.3), else single call.
      try {
        final List<SupervisorDecision> decisions;
        int supTokens = 0;
        if (batchResults.length >= 2) {
          final br = await supervisor.reviewBatch(
            goal: record,
            taskResults: batchResults,
            isCancelled: () => _stopRequested || _pauseRequested,
          );
          decisions = br.value;
          supTokens = br.tokensUsed;
          await auditor.logSupervisor(
            goalId: record.id,
            action: 'review_batch',
            rawOutput: br.rawOutput,
            ok: true,
          );
        } else {
          final one = batchResults.first;
          final task = record.taskById(one['task_id'] as String)!;
          final rr = await supervisor.reviewTask(
            goal: record,
            task: task,
            workerSummary: one['worker_summary'] as String,
            diffText: one['diff'] as String,
            verifyTail: one['verify_output_tail'] as String,
            verdict: task.verdict,
            isCancelled: () => _stopRequested || _pauseRequested,
          );
          decisions = [rr.value];
          supTokens = rr.tokensUsed;
          await auditor.logSupervisor(
            goalId: record.id,
            action: 'review:${task.id}',
            rawOutput: rr.rawOutput,
            ok: true,
          );
        }

        record = record.copyWith(
          tokenUsed: record.tokenUsed + supTokens,
          tokensByRole: _addRoleTokens(
            record.tokensByRole,
            'supervisor',
            supTokens,
          ),
        );

        for (final dec in decisions) {
          final t = record.taskById(dec.taskId);
          if (t == null) continue;
          // Circuit breaker: identical directive repeated 3× (§8).
          final repKey = '${t.id}:${dec.directive.trim()}';
          final repCount = (_directiveRepeatCount[repKey] ?? 0) + 1;
          _directiveRepeatCount[repKey] = repCount;
          if (dec.decision == SupervisorDecisionKind.retryTask &&
              repCount >= 3) {
            record = _replaceTask(
              record,
              t.copyWith(
                status: GoalTaskStatus.blocked,
                lastDirective: 'Circuit breaker: repeated directive 3x',
              ),
            ).copyWith(
              status: GoalStatus.blocked,
              statusReason: 'Circuit breaker triggered on ${t.id}',
            );
            continue;
          }

          switch (dec.decision) {
            case SupervisorDecisionKind.nextTask:
            case SupervisorDecisionKind.done:
              record = _replaceTask(
                record,
                t.copyWith(status: GoalTaskStatus.done),
              );
              break;
            case SupervisorDecisionKind.retryTask:
              if (t.attempts > record.budget.maxRetries) {
                record = _replaceTask(
                  record,
                  t.copyWith(
                    status: GoalTaskStatus.blocked,
                    lastDirective: dec.directive,
                  ),
                );
              } else {
                record = _replaceTask(
                  record,
                  t.copyWith(
                    status: GoalTaskStatus.ready,
                    lastDirective: dec.directive,
                    clearAssignedWorker: true,
                  ),
                );
              }
              break;
            case SupervisorDecisionKind.revisePlan:
              if (dec.updatedPlan != null) {
                record = record.copyWith(
                  plan: dispatcher.mergeRevisedPlan(
                    record.plan,
                    dec.updatedPlan!,
                  ),
                  revisions: record.revisions + 1,
                );
              }
              break;
            case SupervisorDecisionKind.blocked:
              record = _replaceTask(
                record,
                t.copyWith(
                  status: GoalTaskStatus.blocked,
                  lastDirective: dec.reason,
                ),
              ).copyWith(
                status: GoalStatus.blocked,
                statusReason: dec.reason,
              );
              break;
          }

          record = record.appendHistory(
            GoalActor.supervisor,
            'decision',
            '${dec.decision.name} on ${dec.taskId}: ${dec.reason}',
          );
        }
      } catch (e) {
        if (record.linearMode) {
          // Opt-in Linear mode: mark tasks done as unreviewed and keep going (§8).
          for (final one in batchResults) {
            final t = record.taskById(one['task_id'] as String);
            if (t != null && (t.verdict?.pass ?? false)) {
              record = _replaceTask(
                record,
                t.copyWith(status: GoalTaskStatus.done, unreviewed: true),
              );
            }
          }
          record = record.appendHistory(
            GoalActor.dispatcher,
            'note',
            'Supervisor unavailable — Linear mode advanced unreviewed tasks',
          );
        } else {
          record = record
              .copyWith(
                status: GoalStatus.paused,
                statusReason: 'Supervisor unavailable: $e',
              )
              .appendHistory(GoalActor.supervisor, 'error', '$e');
          await _persist(record);
          return record;
        }
      }

      record = dispatcher.refreshQueues(record).copyWith(
        workers: _workerPool!.workerSnapshots,
        history: curator.compactHistory(record.history),
      );
      await _persist(record);
    }

    return record;
  }

  GoalRecord _replaceTask(GoalRecord record, GoalTask updated) {
    return record.copyWith(
      plan: record.plan
          .map((t) => t.id == updated.id ? updated : t)
          .toList(),
    );
  }

  GoalRecord _markInboxRouted(GoalRecord record, String inboxId) {
    return record.copyWith(
      queues: record.queues.copyWith(
        inbox: record.queues.inbox
            .map((m) => m.id == inboxId ? m.copyWith(routed: true) : m)
            .toList(),
      ),
    );
  }

  Map<String, int> _addRoleTokens(
    Map<String, int> current,
    String role,
    int delta,
  ) {
    if (delta <= 0) return current;
    final next = Map<String, int>.from(current);
    next[role] = (next[role] ?? 0) + delta;
    return next;
  }

  Future<void> _persist(GoalRecord record) async {
    await store.save(record);
    onStateUpdated?.call(record);
  }
}
