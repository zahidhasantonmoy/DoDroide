import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../../engine/goal/auditor.dart';
import '../../engine/goal/goal_models.dart';
import '../../engine/goal/goal_store.dart';
import '../../engine/goal/inbox_classifier.dart';
import '../../engine/goal/unattended_evaluator.dart';
import '../../platform/goal_channel.dart';
import '../projects/projects_controller.dart';
import '../storage/storage_repository.dart';

@immutable
class GoalState {
  const GoalState({
    this.activeGoal,
    this.goals = const [],
    this.interruptedGoal,
    this.journalText = '',
    this.logs = const [],
    this.auditEntries = const [],
    this.defaultBudget = const GoalBudget(),
    this.defaultUnattended = const UnattendedConfig(),
    this.defaultMaxWorkers = 2,
    this.defaultLinearMode = false,
    this.defaultPauseOnLowBattery = true,
    this.isExporting = false,
  });

  final GoalRecord? activeGoal;
  final List<GoalRecord> goals;
  final GoalRecord? interruptedGoal;
  final String journalText;
  final List<GoalLogEntry> logs;
  final List<Map<String, dynamic>> auditEntries;
  final GoalBudget defaultBudget;
  final UnattendedConfig defaultUnattended;
  final int defaultMaxWorkers;
  final bool defaultLinearMode;
  final bool defaultPauseOnLowBattery;
  final bool isExporting;

  bool get isAutopilotRunning => activeGoal?.status == GoalStatus.running;

  GoalRecord? goalById(String id) {
    if (activeGoal?.id == id) return activeGoal;
    for (final g in goals) {
      if (g.id == id) return g;
    }
    return null;
  }

  GoalState copyWith({
    GoalRecord? activeGoal,
    bool clearActiveGoal = false,
    List<GoalRecord>? goals,
    GoalRecord? interruptedGoal,
    bool clearInterruptedGoal = false,
    String? journalText,
    List<GoalLogEntry>? logs,
    List<Map<String, dynamic>>? auditEntries,
    GoalBudget? defaultBudget,
    UnattendedConfig? defaultUnattended,
    int? defaultMaxWorkers,
    bool? defaultLinearMode,
    bool? defaultPauseOnLowBattery,
    bool? isExporting,
  }) => GoalState(
    activeGoal: clearActiveGoal ? null : (activeGoal ?? this.activeGoal),
    goals: goals ?? this.goals,
    interruptedGoal: clearInterruptedGoal
        ? null
        : (interruptedGoal ?? this.interruptedGoal),
    journalText: journalText ?? this.journalText,
    logs: logs ?? this.logs,
    auditEntries: auditEntries ?? this.auditEntries,
    defaultBudget: defaultBudget ?? this.defaultBudget,
    defaultUnattended: defaultUnattended ?? this.defaultUnattended,
    defaultMaxWorkers: defaultMaxWorkers ?? this.defaultMaxWorkers,
    defaultLinearMode: defaultLinearMode ?? this.defaultLinearMode,
    defaultPauseOnLowBattery:
        defaultPauseOnLowBattery ?? this.defaultPauseOnLowBattery,
    isExporting: isExporting ?? this.isExporting,
  );
}

class GoalController extends Notifier<GoalState> {
  final GoalChannel _goalChannel = const GoalChannel();
  final InboxClassifier _classifier = const InboxClassifier();

  /// Resolves the active project's absolute filesystem path on Android.
  /// Managed projects store relative paths like `projects/tasky`; joining
  /// with `fastModeRootPath` prevents `errno = 30` read-only root errors.
  String? _resolveProjectRootPath() {
    final activeProj = ref
        .read(projectsControllerProvider)
        .valueOrNull
        ?.activeProject;
    if (activeProj == null || activeProj.path.isEmpty) return null;
    if (activeProj.path.startsWith('/')) return activeProj.path;
    final storage = ref.read(storageControllerProvider).valueOrNull;
    final base = storage?.fastModeRootPath;
    if (base == null || base.isEmpty) return null;
    return p.join(base, activeProj.path);
  }

  GoalStore? _storeForActiveProject() {
    final root = _resolveProjectRootPath();
    if (root == null) return null;
    return GoalStore(projectRootPath: root);
  }

  Auditor? _auditorForActiveProject() {
    final root = _resolveProjectRootPath();
    if (root == null) return null;
    return Auditor(projectRootPath: root);
  }

  @override
  GoalState build() {
    Future.microtask(refreshGoals);
    return const GoalState();
  }

  Future<void> refreshGoals() async {
    final store = _storeForActiveProject();
    if (store == null) return;
    final list = await store.listGoals();
    final interrupted = await store.findInterruptedGoal();
    final active = state.activeGoal ?? (list.isNotEmpty ? list.first : null);
    final journal = active != null ? await store.readJournal(active.id) : '';
    final auditor = _auditorForActiveProject();
    final logs = (active != null && auditor != null)
        ? await auditor.readAllEntries(active.id)
        : const <GoalLogEntry>[];
    final auditEntries = (active != null && auditor != null)
        ? await auditor.readAuditEntries(active.id)
        : const <Map<String, dynamic>>[];

    state = state.copyWith(
      goals: list,
      activeGoal: active,
      interruptedGoal: interrupted,
      journalText: journal,
      logs: logs,
      auditEntries: auditEntries,
    );
  }

  Future<GoalRecord> startGoal(String goalText) async {
    final proj = ref.read(projectsControllerProvider).valueOrNull?.activeProject;
    final id = GoalStore.generateGoalId();
    final record = GoalRecord(
      id: id,
      goal: goalText.trim(),
      status: GoalStatus.running,
      baseBranch: proj?.branch ?? 'main',
      createdAt: DateTime.now(),
      budget: state.defaultBudget,
      maxWorkers: state.defaultMaxWorkers,
      unattended: state.defaultUnattended,
      linearMode: state.defaultLinearMode,
      pauseOnLowBattery: state.defaultPauseOnLowBattery,
      workers: [
        for (var i = 1; i <= state.defaultMaxWorkers; i++)
          GoalWorkerState(
            id: 'W$i',
            branch: 'goal/$id/w$i',
            status: GoalWorkerStatus.idle,
          ),
      ],
      history: [
        GoalHistoryEvent(
          ts: DateTime.now(),
          actor: GoalActor.user,
          event: 'note',
          note: 'Started Goal: ${goalText.trim()}',
        ),
      ],
    );

    final store = _storeForActiveProject();
    if (store != null) {
      await store.save(record);
      await store.appendJournal(
        record.id,
        actor: 'dispatcher',
        bullets: ['Goal initialized: ${record.goal}'],
      );
    }

    await _goalChannel.startGoalService(
      goalId: record.id,
      title: 'Autopilot running',
      body: '0/${record.totalTaskCount} · Planning goal…',
      activeWork: true,
    );

    final updatedList = [record, ...state.goals.where((g) => g.id != record.id)];
    state = state.copyWith(
      activeGoal: record,
      goals: updatedList,
      clearInterruptedGoal: true,
    );
    return record;
  }

  Future<void> pauseGoal([String? goalId]) async {
    final target = goalId != null ? state.goalById(goalId) : state.activeGoal;
    if (target == null) return;
    final updated = target
        .copyWith(
          status: GoalStatus.paused,
          statusReason: 'Paused by user',
        )
        .appendHistory(GoalActor.user, 'decision', 'Paused goal');
    await _saveAndSet(updated);
    await _goalChannel.stopGoalService();
  }

  Future<void> resumeGoal([String? goalId]) async {
    final target = goalId != null ? state.goalById(goalId) : state.activeGoal;
    if (target == null) return;
    final updated = target
        .copyWith(status: GoalStatus.running, clearStatusReason: true)
        .appendHistory(GoalActor.user, 'decision', 'Resumed goal');
    await _saveAndSet(updated);
    await _goalChannel.startGoalService(
      goalId: updated.id,
      title: 'Autopilot running',
      body: '${updated.completedTaskCount}/${updated.totalTaskCount} · Resumed',
      activeWork: true,
    );
  }

  Future<void> stopGoal([String? goalId]) async {
    final target = goalId != null ? state.goalById(goalId) : state.activeGoal;
    if (target == null) return;
    final updated = target
        .copyWith(
          status: GoalStatus.paused,
          statusReason: 'Stopped by user',
        )
        .appendHistory(GoalActor.user, 'decision', 'Stopped goal');
    await _saveAndSet(updated);
    await _goalChannel.stopGoalService();
  }

  Future<void> discardGoal(String goalId) async {
    final store = _storeForActiveProject();
    if (store != null) await store.delete(goalId);
    final nextList = state.goals.where((g) => g.id != goalId).toList();
    state = state.copyWith(
      goals: nextList,
      clearActiveGoal: state.activeGoal?.id == goalId,
      clearInterruptedGoal: state.interruptedGoal?.id == goalId,
    );
  }

  Future<void> toggleUnattended(bool enabled) async {
    final nextCfg = state.defaultUnattended.copyWith(enabled: enabled);
    state = state.copyWith(defaultUnattended: nextCfg);
    final active = state.activeGoal;
    if (active != null) {
      await _saveAndSet(
        active.copyWith(
          unattended: active.unattended.copyWith(enabled: enabled),
        ),
      );
    }
  }

  Future<void> submitInbox(String message, {bool urgent = false}) async {
    final active = state.activeGoal;
    if (active == null) return;
    final activeTasks = active.plan
        .where((t) => t.status == GoalTaskStatus.inProgress)
        .toList();
    final cls = _classifier.classify(message, activeTasks: activeTasks);
    final item = GoalInboxItem(
      id: 'inb_${DateTime.now().microsecondsSinceEpoch}',
      message: message,
      classification: cls,
      createdAt: DateTime.now(),
      urgent: urgent,
    );
    var updated = active
        .copyWith(
          queues: active.queues.copyWith(
            inbox: [...active.queues.inbox, item],
          ),
        )
        .appendHistory(
          GoalActor.user,
          'note',
          'Inbox [${cls.name}${urgent ? ', urgent' : ''}]: $message',
        );
    if (cls == InboxMessageClass.info) {
      final store = _storeForActiveProject();
      await store?.appendJournal(active.id, actor: 'user', bullets: [message]);
    }
    await _saveAndSet(updated);
  }

  Future<void> resolveApproval({
    required String goalId,
    required String approvalId,
    required bool approved,
    bool allowSimilar = false,
  }) async {
    final target = state.goalById(goalId);
    if (target == null) return;
    GoalApprovalItem? matched;
    final nextQueue = target.queues.approval.map((a) {
      if (a.id == approvalId) {
        matched = a.copyWith(
          decision: approved
              ? (allowSimilar ? 'allow_similar' : 'approved')
              : 'denied',
          decidedAt: DateTime.now(),
        );
        return matched!;
      }
      return a;
    }).toList();

    var unattended = target.unattended;
    if (approved &&
        allowSimilar &&
        matched != null &&
        matched!.tier == ApprovalTier.tier1Allowlisted) {
      final pattern = UnattendedEvaluator.suggestSimilarPattern(
        matched!.commandOrPath,
      );
      if (!unattended.allowlist.contains(pattern)) {
        unattended = unattended.copyWith(
          allowlist: [...unattended.allowlist, pattern],
        );
      }
    }

    await _saveAndSet(
      target
          .copyWith(
            queues: target.queues.copyWith(approval: nextQueue),
            unattended: unattended,
          )
          .appendHistory(
            GoalActor.user,
            'decision',
            'Approval $approvalId: ${approved ? (allowSimilar ? 'allow_similar' : 'approved') : 'denied'}',
          ),
    );
  }

  void updateDefaults({
    GoalBudget? budget,
    UnattendedConfig? unattended,
    int? maxWorkers,
    bool? linearMode,
    bool? pauseOnLowBattery,
  }) {
    state = state.copyWith(
      defaultBudget: budget,
      defaultUnattended: unattended,
      defaultMaxWorkers: maxWorkers?.clamp(1, 3),
      defaultLinearMode: linearMode,
      defaultPauseOnLowBattery: pauseOnLowBattery,
    );
  }

  Future<String?> exportLogsZip(String goalId) async {
    final auditor = _auditorForActiveProject();
    if (auditor == null) return null;
    state = state.copyWith(isExporting: true);
    try {
      final sourceDir = auditor.goalLogDir(goalId);
      final destZip = p.join(
        auditor.projectRootPath,
        'logs',
        '$goalId-logs.zip',
      );
      await Directory(p.dirname(destZip)).create(recursive: true);
      final ok = await _goalChannel.zipGoalLogs(
        sourceDir: sourceDir,
        destZip: destZip,
      );
      return ok ? destZip : sourceDir;
    } finally {
      state = state.copyWith(isExporting: false);
    }
  }

  Future<void> _saveAndSet(GoalRecord updated) async {
    final store = _storeForActiveProject();
    if (store != null) await store.save(updated);
    final list = state.goals.any((g) => g.id == updated.id)
        ? state.goals.map((g) => g.id == updated.id ? updated : g).toList()
        : [updated, ...state.goals];
    final interrupted = updated.isInterrupted
        ? updated
        : (state.interruptedGoal?.id == updated.id
              ? null
              : state.interruptedGoal);
    state = state.copyWith(
      activeGoal: state.activeGoal?.id == updated.id
          ? updated
          : state.activeGoal,
      goals: list,
      interruptedGoal: interrupted,
      clearInterruptedGoal:
          !updated.isInterrupted && state.interruptedGoal?.id == updated.id,
    );
  }
}

final goalControllerProvider = NotifierProvider<GoalController, GoalState>(
  GoalController.new,
);
