import 'package:flutter/foundation.dart';

/// Top-level Goal (Autopilot) lifecycle states (§12).
enum GoalStatus { running, paused, blocked, done, failed }

/// Task node states inside a Goal DAG (§12).
enum GoalTaskStatus {
  pending,
  ready,
  inProgress,
  inReview,
  done,
  failed,
  blocked,
}

/// Worker execution slot states (§12).
enum GoalWorkerStatus { idle, busy, paused }

/// Strict Supervisor reviewer decisions (§13.2).
enum SupervisorDecisionKind {
  nextTask,
  retryTask,
  revisePlan,
  blocked,
  done,
}

/// Inbox classification classes produced by the rule-based InboxClassifier (§6).
enum InboxMessageClass { control, currentTask, scope, info }

/// Tiered auto-approval classification (§9).
enum ApprovalTier { tier0Auto, tier1Allowlisted, tier2HardStop }

/// Actor names recorded in `history` (§12).
enum GoalActor { supervisor, worker, verifier, dispatcher, user, auditor }

@immutable
class GoalBudget {
  const GoalBudget({
    this.maxTasks = 15,
    this.maxStepsPerTask = 40,
    this.maxRetries = 2,
    this.tokenBudget = 400000,
    this.perWorkerTokenBudget = 150000,
    this.deadlineMinutes = 120,
  });

  final int maxTasks;
  final int maxStepsPerTask;
  final int maxRetries;
  final int tokenBudget;
  final int perWorkerTokenBudget;
  final int deadlineMinutes;

  GoalBudget copyWith({
    int? maxTasks,
    int? maxStepsPerTask,
    int? maxRetries,
    int? tokenBudget,
    int? perWorkerTokenBudget,
    int? deadlineMinutes,
  }) => GoalBudget(
    maxTasks: maxTasks ?? this.maxTasks,
    maxStepsPerTask: maxStepsPerTask ?? this.maxStepsPerTask,
    maxRetries: maxRetries ?? this.maxRetries,
    tokenBudget: tokenBudget ?? this.tokenBudget,
    perWorkerTokenBudget: perWorkerTokenBudget ?? this.perWorkerTokenBudget,
    deadlineMinutes: deadlineMinutes ?? this.deadlineMinutes,
  );

  Map<String, dynamic> toJson() => {
    'max_tasks': maxTasks,
    'max_steps_per_task': maxStepsPerTask,
    'max_retries': maxRetries,
    'token_budget': tokenBudget,
    'per_worker_token_budget': perWorkerTokenBudget,
    'deadline_minutes': deadlineMinutes,
  };

  factory GoalBudget.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const GoalBudget();
    return GoalBudget(
      maxTasks: (json['max_tasks'] as num?)?.toInt() ?? 15,
      maxStepsPerTask: (json['max_steps_per_task'] as num?)?.toInt() ?? 40,
      maxRetries: (json['max_retries'] as num?)?.toInt() ?? 2,
      tokenBudget: (json['token_budget'] as num?)?.toInt() ?? 400000,
      perWorkerTokenBudget:
          (json['per_worker_token_budget'] as num?)?.toInt() ?? 150000,
      deadlineMinutes: (json['deadline_minutes'] as num?)?.toInt() ?? 120,
    );
  }
}

@immutable
class GoalWorkerState {
  const GoalWorkerState({
    required this.id,
    required this.branch,
    this.status = GoalWorkerStatus.idle,
    this.currentTask,
    this.tokensUsed = 0,
    this.stepsDone = 0,
    this.lastActivity,
  });

  final String id;
  final String branch;
  final GoalWorkerStatus status;
  final String? currentTask;
  final int tokensUsed;
  final int stepsDone;
  final String? lastActivity;

  GoalWorkerState copyWith({
    String? branch,
    GoalWorkerStatus? status,
    String? currentTask,
    bool clearCurrentTask = false,
    int? tokensUsed,
    int? stepsDone,
    String? lastActivity,
  }) => GoalWorkerState(
    id: id,
    branch: branch ?? this.branch,
    status: status ?? this.status,
    currentTask: clearCurrentTask ? null : (currentTask ?? this.currentTask),
    tokensUsed: tokensUsed ?? this.tokensUsed,
    stepsDone: stepsDone ?? this.stepsDone,
    lastActivity: lastActivity ?? this.lastActivity,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'branch': branch,
    'status': status.name,
    'current_task': currentTask,
    'tokens_used': tokensUsed,
    'steps_done': stepsDone,
    if (lastActivity != null) 'last_activity': lastActivity,
  };

  factory GoalWorkerState.fromJson(Map<String, dynamic> json) {
    final statusName = (json['status'] as String?) ?? 'idle';
    return GoalWorkerState(
      id: (json['id'] as String?) ?? 'W1',
      branch: (json['branch'] as String?) ?? 'goal/unknown/w1',
      status: GoalWorkerStatus.values.firstWhere(
        (v) => v.name == statusName,
        orElse: () => GoalWorkerStatus.idle,
      ),
      currentTask: json['current_task'] as String?,
      tokensUsed: (json['tokens_used'] as num?)?.toInt() ?? 0,
      stepsDone: (json['steps_done'] as num?)?.toInt() ?? 0,
      lastActivity: json['last_activity'] as String?,
    );
  }
}

@immutable
class VerdictItem {
  const VerdictItem({
    required this.criterion,
    required this.pass,
    this.evidence = '',
  });

  final String criterion;
  final bool pass;
  final String evidence;

  Map<String, dynamic> toJson() => {
    'criterion': criterion,
    'pass': pass,
    'evidence': evidence,
  };

  factory VerdictItem.fromJson(dynamic raw) {
    if (raw is String) {
      final isPass = raw.startsWith('✔') || raw.toLowerCase().startsWith('pass');
      return VerdictItem(criterion: raw, pass: isPass);
    }
    if (raw is Map) {
      return VerdictItem(
        criterion: (raw['criterion'] ?? '').toString(),
        pass: raw['pass'] == true,
        evidence: (raw['evidence'] ?? '').toString(),
      );
    }
    return const VerdictItem(criterion: '', pass: false);
  }
}

@immutable
class GoalVerdict {
  const GoalVerdict({
    required this.pass,
    this.items = const [],
    this.adversarialNotes = '',
    this.flaky = false,
  });

  final bool pass;
  final List<VerdictItem> items;
  final String adversarialNotes;
  final bool flaky;

  Map<String, dynamic> toJson() => {
    'pass': pass,
    'verdict': pass ? 'pass' : 'fail',
    'items': items.map((e) => e.toJson()).toList(),
    if (adversarialNotes.isNotEmpty) 'adversarial_notes': adversarialNotes,
    if (flaky) 'flaky': true,
  };

  factory GoalVerdict.fromJson(Map<String, dynamic> json) {
    final verdictStr = json['verdict']?.toString().toLowerCase();
    final pass = json['pass'] is bool
        ? json['pass'] as bool
        : (verdictStr == 'pass');
    final rawItems = (json['items'] as List?) ?? const [];
    return GoalVerdict(
      pass: pass,
      items: rawItems.map(VerdictItem.fromJson).toList(),
      adversarialNotes: (json['adversarial_notes'] ?? '').toString(),
      flaky: json['flaky'] == true,
    );
  }
}

@immutable
class GoalTask {
  const GoalTask({
    required this.id,
    required this.title,
    this.detail = '',
    this.acceptance = const [],
    this.verifyCmd,
    this.deps = const [],
    this.lockedFiles = const [],
    this.status = GoalTaskStatus.pending,
    this.assignedWorker,
    this.attempts = 0,
    this.stepsDone = 0,
    this.pinned = false,
    this.estimatedMinutes = 5,
    this.workerSummary,
    this.verdict,
    this.lastDirective,
    this.unreviewed = false,
    this.isRepair = false,
  });

  final String id;
  final String title;
  final String detail;
  final List<String> acceptance;
  final String? verifyCmd;
  final List<String> deps;
  final List<String> lockedFiles;
  final GoalTaskStatus status;
  final String? assignedWorker;
  final int attempts;
  final int stepsDone;
  final bool pinned;
  final int estimatedMinutes;
  final String? workerSummary;
  final GoalVerdict? verdict;
  final String? lastDirective;
  final bool unreviewed;
  final bool isRepair;

  GoalTask copyWith({
    String? title,
    String? detail,
    List<String>? acceptance,
    String? verifyCmd,
    List<String>? deps,
    List<String>? lockedFiles,
    GoalTaskStatus? status,
    String? assignedWorker,
    bool clearAssignedWorker = false,
    int? attempts,
    int? stepsDone,
    bool? pinned,
    int? estimatedMinutes,
    String? workerSummary,
    GoalVerdict? verdict,
    String? lastDirective,
    bool? unreviewed,
    bool? isRepair,
  }) => GoalTask(
    id: id,
    title: title ?? this.title,
    detail: detail ?? this.detail,
    acceptance: acceptance ?? this.acceptance,
    verifyCmd: verifyCmd ?? this.verifyCmd,
    deps: deps ?? this.deps,
    lockedFiles: lockedFiles ?? this.lockedFiles,
    status: status ?? this.status,
    assignedWorker: clearAssignedWorker
        ? null
        : (assignedWorker ?? this.assignedWorker),
    attempts: attempts ?? this.attempts,
    stepsDone: stepsDone ?? this.stepsDone,
    pinned: pinned ?? this.pinned,
    estimatedMinutes: estimatedMinutes ?? this.estimatedMinutes,
    workerSummary: workerSummary ?? this.workerSummary,
    verdict: verdict ?? this.verdict,
    lastDirective: lastDirective ?? this.lastDirective,
    unreviewed: unreviewed ?? this.unreviewed,
    isRepair: isRepair ?? this.isRepair,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'detail': detail,
    'acceptance': acceptance,
    'verify_cmd': verifyCmd,
    'deps': deps,
    'locked_files': lockedFiles,
    'status': _taskStatusToWire(status),
    'assigned_worker': assignedWorker,
    'attempts': attempts,
    'steps_done': stepsDone,
    'pinned': pinned,
    'estimated_minutes': estimatedMinutes,
    if (workerSummary != null) 'worker_summary': workerSummary,
    if (verdict != null) 'verdict': verdict!.toJson(),
    if (lastDirective != null) 'last_directive': lastDirective,
    if (unreviewed) 'unreviewed': true,
    if (isRepair) 'is_repair': true,
  };

  factory GoalTask.fromJson(Map<String, dynamic> json) => GoalTask(
    id: (json['id'] ?? '').toString(),
    title: (json['title'] ?? '').toString(),
    detail: (json['detail'] ?? '').toString(),
    acceptance: ((json['acceptance'] as List?) ?? const [])
        .map((e) => e.toString())
        .toList(),
    verifyCmd: json['verify_cmd']?.toString(),
    deps: ((json['deps'] as List?) ?? const [])
        .map((e) => e.toString())
        .toList(),
    lockedFiles: ((json['locked_files'] as List?) ?? const [])
        .map((e) => e.toString())
        .toList(),
    status: _taskStatusFromWire(json['status']?.toString()),
    assignedWorker: json['assigned_worker']?.toString(),
    attempts: (json['attempts'] as num?)?.toInt() ?? 0,
    stepsDone: (json['steps_done'] as num?)?.toInt() ?? 0,
    pinned: json['pinned'] == true,
    estimatedMinutes: (json['estimated_minutes'] as num?)?.toInt() ?? 5,
    workerSummary: json['worker_summary']?.toString(),
    verdict: json['verdict'] is Map<String, dynamic>
        ? GoalVerdict.fromJson(json['verdict'] as Map<String, dynamic>)
        : null,
    lastDirective: json['last_directive']?.toString(),
    unreviewed: json['unreviewed'] == true,
    isRepair: json['is_repair'] == true,
  );
}

@immutable
class GoalApprovalItem {
  const GoalApprovalItem({
    required this.id,
    required this.taskId,
    required this.actionKind,
    required this.commandOrPath,
    required this.tier,
    required this.riskScore,
    required this.reason,
    required this.requestedBy,
    required this.createdAt,
    this.decision,
    this.decidedAt,
    this.ruleMatched,
    this.autoApproved = false,
  });

  final String id;
  final String taskId;
  final String actionKind;
  final String commandOrPath;
  final ApprovalTier tier;
  final int riskScore;
  final String reason;
  final String requestedBy;
  final DateTime createdAt;
  final String? decision; // approved | denied | allow_similar
  final DateTime? decidedAt;
  final String? ruleMatched;
  final bool autoApproved;

  GoalApprovalItem copyWith({
    String? decision,
    DateTime? decidedAt,
  }) => GoalApprovalItem(
    id: id,
    taskId: taskId,
    actionKind: actionKind,
    commandOrPath: commandOrPath,
    tier: tier,
    riskScore: riskScore,
    reason: reason,
    requestedBy: requestedBy,
    createdAt: createdAt,
    decision: decision ?? this.decision,
    decidedAt: decidedAt ?? this.decidedAt,
    ruleMatched: ruleMatched,
    autoApproved: autoApproved,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'task_id': taskId,
    'action_kind': actionKind,
    'command_or_path': commandOrPath,
    'tier': tier.name,
    'risk_score': riskScore,
    'reason': reason,
    'requested_by': requestedBy,
    'created_at': createdAt.toIso8601String(),
    if (decision != null) 'decision': decision,
    if (decidedAt != null) 'decided_at': decidedAt!.toIso8601String(),
    if (ruleMatched != null) 'rule_matched': ruleMatched,
    'auto_approved': autoApproved,
  };

  factory GoalApprovalItem.fromJson(Map<String, dynamic> json) {
    final tierStr = json['tier']?.toString() ?? 'tier1Allowlisted';
    return GoalApprovalItem(
      id: (json['id'] ?? '').toString(),
      taskId: (json['task_id'] ?? '').toString(),
      actionKind: (json['action_kind'] ?? 'command').toString(),
      commandOrPath: (json['command_or_path'] ?? '').toString(),
      tier: ApprovalTier.values.firstWhere(
        (v) => v.name == tierStr,
        orElse: () => ApprovalTier.tier1Allowlisted,
      ),
      riskScore: (json['risk_score'] as num?)?.toInt() ?? 50,
      reason: (json['reason'] ?? '').toString(),
      requestedBy: (json['requested_by'] ?? 'W1').toString(),
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
      decision: json['decision']?.toString(),
      decidedAt: DateTime.tryParse(json['decided_at']?.toString() ?? ''),
      ruleMatched: json['rule_matched']?.toString(),
      autoApproved: json['auto_approved'] == true,
    );
  }
}

@immutable
class GoalRetryItem {
  const GoalRetryItem({
    required this.taskId,
    required this.attempt,
    required this.nextRetryAt,
    required this.reason,
  });

  final String taskId;
  final int attempt;
  final DateTime nextRetryAt;
  final String reason;

  Map<String, dynamic> toJson() => {
    'task_id': taskId,
    'attempt': attempt,
    'next_retry_at': nextRetryAt.toIso8601String(),
    'reason': reason,
  };

  factory GoalRetryItem.fromJson(Map<String, dynamic> json) => GoalRetryItem(
    taskId: (json['task_id'] ?? '').toString(),
    attempt: (json['attempt'] as num?)?.toInt() ?? 1,
    nextRetryAt:
        DateTime.tryParse(json['next_retry_at']?.toString() ?? '') ??
        DateTime.now(),
    reason: (json['reason'] ?? '').toString(),
  );
}

@immutable
class GoalInboxItem {
  const GoalInboxItem({
    required this.id,
    required this.message,
    required this.classification,
    required this.createdAt,
    this.urgent = false,
    this.routed = false,
    this.targetTaskId,
  });

  final String id;
  final String message;
  final InboxMessageClass classification;
  final DateTime createdAt;
  final bool urgent;
  final bool routed;
  final String? targetTaskId;

  GoalInboxItem copyWith({
    bool? routed,
    String? targetTaskId,
  }) => GoalInboxItem(
    id: id,
    message: message,
    classification: classification,
    createdAt: createdAt,
    urgent: urgent,
    routed: routed ?? this.routed,
    targetTaskId: targetTaskId ?? this.targetTaskId,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'message': message,
    'classification': classification.name,
    'created_at': createdAt.toIso8601String(),
    'urgent': urgent,
    'routed': routed,
    if (targetTaskId != null) 'target_task_id': targetTaskId,
  };

  factory GoalInboxItem.fromJson(Map<String, dynamic> json) {
    final cls = json['classification']?.toString() ?? 'info';
    return GoalInboxItem(
      id: (json['id'] ?? '').toString(),
      message: (json['message'] ?? '').toString(),
      classification: InboxMessageClass.values.firstWhere(
        (v) => v.name == cls,
        orElse: () => InboxMessageClass.info,
      ),
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
      urgent: json['urgent'] == true,
      routed: json['routed'] == true,
      targetTaskId: json['target_task_id']?.toString(),
    );
  }
}

@immutable
class GoalQueues {
  const GoalQueues({
    this.ready = const [],
    this.approval = const [],
    this.retry = const [],
    this.inbox = const [],
  });

  final List<String> ready;
  final List<GoalApprovalItem> approval;
  final List<GoalRetryItem> retry;
  final List<GoalInboxItem> inbox;

  int get unreadInboxCount => inbox.where((m) => !m.routed).length;
  int get pendingApprovalCount =>
      approval.where((a) => a.decision == null).length;

  GoalQueues copyWith({
    List<String>? ready,
    List<GoalApprovalItem>? approval,
    List<GoalRetryItem>? retry,
    List<GoalInboxItem>? inbox,
  }) => GoalQueues(
    ready: ready ?? this.ready,
    approval: approval ?? this.approval,
    retry: retry ?? this.retry,
    inbox: inbox ?? this.inbox,
  );

  Map<String, dynamic> toJson() => {
    'ready': ready,
    'approval': approval.map((e) => e.toJson()).toList(),
    'retry': retry.map((e) => e.toJson()).toList(),
    'inbox': inbox.map((e) => e.toJson()).toList(),
  };

  factory GoalQueues.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const GoalQueues();
    return GoalQueues(
      ready: ((json['ready'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      approval: ((json['approval'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(GoalApprovalItem.fromJson)
          .toList(),
      retry: ((json['retry'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(GoalRetryItem.fromJson)
          .toList(),
      inbox: ((json['inbox'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(GoalInboxItem.fromJson)
          .toList(),
    );
  }
}

@immutable
class UnattendedConfig {
  const UnattendedConfig({
    this.enabled = false,
    this.until,
    this.allowlist = defaultAllowlist,
    this.riskThreshold = 40,
  });

  static const List<String> defaultAllowlist = [
    './gradlew *',
    './mvnw *',
    'npm *',
    'npx *',
    'pip install *',
    'git push origin goal/*',
  ];

  final bool enabled;
  final DateTime? until;
  final List<String> allowlist;
  final int riskThreshold;

  bool isActive([DateTime? now]) {
    if (!enabled) return false;
    final current = now ?? DateTime.now();
    if (until != null && current.isAfter(until!)) return false;
    return true;
  }

  UnattendedConfig copyWith({
    bool? enabled,
    DateTime? until,
    bool clearUntil = false,
    List<String>? allowlist,
    int? riskThreshold,
  }) => UnattendedConfig(
    enabled: enabled ?? this.enabled,
    until: clearUntil ? null : (until ?? this.until),
    allowlist: allowlist ?? this.allowlist,
    riskThreshold: riskThreshold ?? this.riskThreshold,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'until': until?.toIso8601String(),
    'allowlist': allowlist,
    'risk_threshold': riskThreshold,
  };

  factory UnattendedConfig.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const UnattendedConfig();
    return UnattendedConfig(
      enabled: json['enabled'] == true,
      until: DateTime.tryParse(json['until']?.toString() ?? ''),
      allowlist: ((json['allowlist'] as List?) ?? defaultAllowlist)
          .map((e) => e.toString())
          .toList(),
      riskThreshold: (json['risk_threshold'] as num?)?.toInt() ?? 40,
    );
  }
}

@immutable
class GoalHistoryEvent {
  const GoalHistoryEvent({
    required this.ts,
    required this.actor,
    required this.event,
    required this.note,
  });

  final DateTime ts;
  final GoalActor actor;
  final String event; // decision | tool | note | error | lock | merge
  final String note;

  Map<String, dynamic> toJson() => {
    'ts': ts.toIso8601String(),
    'actor': actor.name,
    'event': event,
    'note': note,
  };

  factory GoalHistoryEvent.fromJson(Map<String, dynamic> json) {
    final actorName = (json['actor'] ?? 'dispatcher').toString();
    return GoalHistoryEvent(
      ts: DateTime.tryParse(json['ts']?.toString() ?? '') ?? DateTime.now(),
      actor: GoalActor.values.firstWhere(
        (v) => v.name == actorName,
        orElse: () => GoalActor.dispatcher,
      ),
      event: (json['event'] ?? 'note').toString(),
      note: (json['note'] ?? '').toString(),
    );
  }
}

@immutable
class GoalRecord {
  const GoalRecord({
    required this.id,
    required this.goal,
    required this.status,
    required this.baseBranch,
    required this.createdAt,
    this.completedAt,
    this.statusReason,
    this.budget = const GoalBudget(),
    this.maxWorkers = 2,
    this.effectiveMaxWorkers,
    this.workers = const [],
    this.plan = const [],
    this.queues = const GoalQueues(),
    this.unattended = const UnattendedConfig(),
    this.linearMode = false,
    this.pauseOnLowBattery = true,
    this.tokenUsed = 0,
    this.tokensByRole = const {},
    this.tokensByTier = const {},
    this.escalatedTasksCount = 0,
    this.revisions = 0,
    this.autoApprovedCount = 0,
    this.tier1AutoApprovedCount = 0,
    this.filesChanged = const [],
    this.finalChecklist,
    this.history = const [],
  });

  final String id;
  final String goal;
  final GoalStatus status;
  final String baseBranch;
  final DateTime createdAt;
  final DateTime? completedAt;
  final String? statusReason;
  final GoalBudget budget;
  final int maxWorkers;
  final int? effectiveMaxWorkers;
  final List<GoalWorkerState> workers;
  final List<GoalTask> plan;
  final GoalQueues queues;
  final UnattendedConfig unattended;
  final bool linearMode;
  final bool pauseOnLowBattery;
  final int tokenUsed;
  final Map<String, int> tokensByRole;
  final Map<String, int> tokensByTier;
  final int escalatedTasksCount;
  final int revisions;
  final int autoApprovedCount;
  final int tier1AutoApprovedCount;
  final List<String> filesChanged;
  final GoalVerdict? finalChecklist;
  final List<GoalHistoryEvent> history;

  int get completedTaskCount =>
      plan.where((t) => t.status == GoalTaskStatus.done).length;
  int get totalTaskCount => plan.length;
  double get progress =>
      totalTaskCount == 0 ? 0.0 : completedTaskCount / totalTaskCount;
  bool get isInterrupted =>
      status == GoalStatus.running ||
      status == GoalStatus.paused ||
      status == GoalStatus.blocked;

  GoalTask? taskById(String taskId) {
    for (final t in plan) {
      if (t.id == taskId) return t;
    }
    return null;
  }

  GoalRecord copyWith({
    GoalStatus? status,
    String? baseBranch,
    DateTime? completedAt,
    String? statusReason,
    bool clearStatusReason = false,
    GoalBudget? budget,
    int? maxWorkers,
    int? effectiveMaxWorkers,
    List<GoalWorkerState>? workers,
    List<GoalTask>? plan,
    GoalQueues? queues,
    UnattendedConfig? unattended,
    bool? linearMode,
    bool? pauseOnLowBattery,
    int? tokenUsed,
    Map<String, int>? tokensByRole,
    Map<String, int>? tokensByTier,
    int? escalatedTasksCount,
    int? revisions,
    int? autoApprovedCount,
    int? tier1AutoApprovedCount,
    List<String>? filesChanged,
    GoalVerdict? finalChecklist,
    List<GoalHistoryEvent>? history,
  }) => GoalRecord(
    id: id,
    goal: goal,
    status: status ?? this.status,
    baseBranch: baseBranch ?? this.baseBranch,
    createdAt: createdAt,
    completedAt: completedAt ?? this.completedAt,
    statusReason: clearStatusReason
        ? null
        : (statusReason ?? this.statusReason),
    budget: budget ?? this.budget,
    maxWorkers: maxWorkers ?? this.maxWorkers,
    effectiveMaxWorkers: effectiveMaxWorkers ?? this.effectiveMaxWorkers,
    workers: workers ?? this.workers,
    plan: plan ?? this.plan,
    queues: queues ?? this.queues,
    unattended: unattended ?? this.unattended,
    linearMode: linearMode ?? this.linearMode,
    pauseOnLowBattery: pauseOnLowBattery ?? this.pauseOnLowBattery,
    tokenUsed: tokenUsed ?? this.tokenUsed,
    tokensByRole: tokensByRole ?? this.tokensByRole,
    tokensByTier: tokensByTier ?? this.tokensByTier,
    escalatedTasksCount: escalatedTasksCount ?? this.escalatedTasksCount,
    revisions: revisions ?? this.revisions,
    autoApprovedCount: autoApprovedCount ?? this.autoApprovedCount,
    tier1AutoApprovedCount:
        tier1AutoApprovedCount ?? this.tier1AutoApprovedCount,
    filesChanged: filesChanged ?? this.filesChanged,
    finalChecklist: finalChecklist ?? this.finalChecklist,
    history: history ?? this.history,
  );

  GoalRecord appendHistory(GoalActor actor, String event, String note) {
    final entry = GoalHistoryEvent(
      ts: DateTime.now(),
      actor: actor,
      event: event,
      note: note,
    );
    return copyWith(history: [...history, entry]);
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'goal': goal,
    'status': status.name,
    'base_branch': baseBranch,
    'created_at': createdAt.toIso8601String(),
    if (completedAt != null) 'completed_at': completedAt!.toIso8601String(),
    if (statusReason != null) 'status_reason': statusReason,
    'budget': budget.toJson(),
    'max_workers': maxWorkers,
    if (effectiveMaxWorkers != null)
      'effective_max_workers': effectiveMaxWorkers,
    'workers': workers.map((e) => e.toJson()).toList(),
    'plan': plan.map((e) => e.toJson()).toList(),
    'queues': queues.toJson(),
    'unattended': unattended.toJson(),
    'linear_mode': linearMode,
    'pause_on_low_battery': pauseOnLowBattery,
    'token_used': tokenUsed,
    'tokens_by_role': tokensByRole,
    'tokens_by_tier': tokensByTier,
    'escalated_tasks_count': escalatedTasksCount,
    'revisions': revisions,
    'auto_approved_count': autoApprovedCount,
    'tier1_auto_approved_count': tier1AutoApprovedCount,
    'files_changed': filesChanged,
    if (finalChecklist != null) 'final_checklist': finalChecklist!.toJson(),
    'history': history.map((e) => e.toJson()).toList(),
  };

  factory GoalRecord.fromJson(Map<String, dynamic> json) {
    final statusName = (json['status'] ?? 'paused').toString();
    final rawTokensByRole = (json['tokens_by_role'] as Map?) ?? const {};
    final rawTokensByTier = (json['tokens_by_tier'] as Map?) ?? const {};
    return GoalRecord(
      id: (json['id'] ?? '').toString(),
      goal: (json['goal'] ?? '').toString(),
      status: GoalStatus.values.firstWhere(
        (v) => v.name == statusName,
        orElse: () => GoalStatus.paused,
      ),
      baseBranch: (json['base_branch'] ?? 'main').toString(),
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
      completedAt: DateTime.tryParse(json['completed_at']?.toString() ?? ''),
      statusReason: json['status_reason']?.toString(),
      budget: GoalBudget.fromJson(json['budget'] as Map<String, dynamic>?),
      maxWorkers: ((json['max_workers'] as num?)?.toInt() ?? 2).clamp(1, 3),
      effectiveMaxWorkers: (json['effective_max_workers'] as num?)?.toInt(),
      workers: ((json['workers'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(GoalWorkerState.fromJson)
          .toList(),
      plan: ((json['plan'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(GoalTask.fromJson)
          .toList(),
      queues: GoalQueues.fromJson(json['queues'] as Map<String, dynamic>?),
      unattended: UnattendedConfig.fromJson(
        json['unattended'] as Map<String, dynamic>?,
      ),
      linearMode: json['linear_mode'] == true,
      pauseOnLowBattery: json['pause_on_low_battery'] != false,
      tokenUsed: (json['token_used'] as num?)?.toInt() ?? 0,
      tokensByRole: rawTokensByRole.map(
        (k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0),
      ),
      tokensByTier: rawTokensByTier.map(
        (k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0),
      ),
      escalatedTasksCount:
          (json['escalated_tasks_count'] as num?)?.toInt() ?? 0,
      revisions: (json['revisions'] as num?)?.toInt() ?? 0,
      autoApprovedCount: (json['auto_approved_count'] as num?)?.toInt() ?? 0,
      tier1AutoApprovedCount:
          (json['tier1_auto_approved_count'] as num?)?.toInt() ?? 0,
      filesChanged: ((json['files_changed'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      finalChecklist: json['final_checklist'] is Map<String, dynamic>
          ? GoalVerdict.fromJson(
              json['final_checklist'] as Map<String, dynamic>,
            )
          : null,
      history: ((json['history'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(GoalHistoryEvent.fromJson)
          .toList(),
    );
  }
}

String _taskStatusToWire(GoalTaskStatus s) => switch (s) {
  GoalTaskStatus.inProgress => 'in_progress',
  GoalTaskStatus.inReview => 'in_review',
  _ => s.name,
};

GoalTaskStatus _taskStatusFromWire(String? raw) => switch (raw) {
  'pending' => GoalTaskStatus.pending,
  'ready' => GoalTaskStatus.ready,
  'in_progress' => GoalTaskStatus.inProgress,
  'in_review' => GoalTaskStatus.inReview,
  'done' => GoalTaskStatus.done,
  'failed' => GoalTaskStatus.failed,
  'blocked' => GoalTaskStatus.blocked,
  _ => GoalTaskStatus.pending,
};
