import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/goal/goal_models.dart';
import 'goal_controller.dart';
import 'goal_widgets.dart';

/// Normative **Goal card** rendered in Chat (§1 & §16.2) matching Stitch
/// `card-goal-status`: progress ring, task checklist, Unattended toggle,
/// Pause/Stop buttons, and `Tasks | Activity` tabs.
class GoalChatCard extends ConsumerStatefulWidget {
  const GoalChatCard({super.key, required this.goal});

  final GoalRecord goal;

  @override
  ConsumerState<GoalChatCard> createState() => _GoalChatCardState();
}

class _GoalChatCardState extends ConsumerState<GoalChatCard> {
  String _tab = 'tasks'; // tasks | activity

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final goal = widget.goal;
    final (sLabel, sTone) = goalStatusBadge(goal.status);
    final notifier = ref.read(goalControllerProvider.notifier);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(
          color: goal.status == GoalStatus.running
              ? c.modeGoal
              : c.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              GoalProgressRing(
                completed: goal.completedTaskCount,
                total: goal.totalTaskCount,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    CadenceStatusChip(
                      label: sLabel,
                      showDot: goal.status == GoalStatus.running,
                      tone: sTone,
                    ),
                    if (goal.queues.unreadInboxCount > 0)
                      CadenceStatusChip(
                        label:
                            '${goal.queues.unreadInboxCount} ${l10n.t('goalInbox')}',
                        tone: CadenceChipTone.goal,
                      ),
                  ],
                ),
              ),
            ],
          ),
                    const SizedBox(height: 6),
                    Text(
                      goal.goal,
                      style: CadenceTypography.titleSm.copyWith(
                        color: c.onSurface,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              if (goal.status == GoalStatus.running)
                IconButton(
                  tooltip: l10n.t('goalPause'),
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: () => notifier.pauseGoal(goal.id),
                  icon: Icon(Icons.pause, color: c.onSurfaceVariant),
                )
              else if (goal.status == GoalStatus.paused)
                IconButton(
                  tooltip: l10n.t('goalResume'),
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: () => notifier.resumeGoal(goal.id),
                  icon: Icon(Icons.play_arrow, color: c.modeGoal),
                ),
              IconButton(
                tooltip: l10n.t('goalStop'),
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                padding: EdgeInsets.zero,
                onPressed: () => notifier.stopGoal(goal.id),
                icon: Icon(Icons.stop, color: c.onErrorContainer),
              ),
            ],
          ),
          if (goal.statusReason != null && goal.statusReason!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              goal.statusReason!,
              style: CadenceTypography.bodySm.copyWith(
                color: c.onWarningContainer,
              ),
            ),
          ],
          const SizedBox(height: 10),
          // Unattended quick toggle row
          Row(
            children: [
              Icon(
                Icons.shield_outlined,
                size: 16,
                color: goal.unattended.enabled
                    ? c.onSuccessContainer
                    : c.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                l10n.t('goalUnattended'),
                style: CadenceTypography.labelSm.copyWith(color: c.onSurface),
              ),
              const Spacer(),
              Switch(
                value: goal.unattended.enabled,
                activeColor: c.modeGoal,
                onChanged: (v) => notifier.toggleUnattended(v),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Tab Strip: Tasks | Activity
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _CardTabBtn(
                label: '${l10n.t('goalTasks')} (${goal.plan.length})',
                selected: _tab == 'tasks',
                onTap: () => setState(() => _tab = 'tasks'),
              ),
              _CardTabBtn(
                label: l10n.t('goalActivity'),
                selected: _tab == 'activity',
                onTap: () => setState(() => _tab = 'activity'),
              ),
              TextButton(
                onPressed: () => context.go('/goals/${goal.id}/logs'),
                child: Text(
                  'Logs',
                  style: CadenceTypography.labelSm.copyWith(color: c.accent),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_tab == 'tasks')
            Column(
              children: [
                if (goal.plan.isEmpty)
                  Text(
                    'Planning task DAG…',
                    style: CadenceTypography.bodySm.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                  ),
                for (final task in goal.plan)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: _TaskChecklistRow(task: task),
                  ),
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    CadenceStatusChip(
                      label: '${l10n.t('goalReady')}: ${goal.queues.ready.length}',
                      tone: CadenceChipTone.plan,
                    ),
                    CadenceStatusChip(
                      label:
                          '${l10n.t('goalApprovals')}: ${goal.queues.pendingApprovalCount}',
                      tone: goal.queues.pendingApprovalCount > 0
                          ? CadenceChipTone.warning
                          : CadenceChipTone.neutral,
                    ),
                    CadenceStatusChip(
                      label: '${l10n.t('goalRetry')}: ${goal.queues.retry.length}',
                      tone: CadenceChipTone.neutral,
                    ),
                    CadenceStatusChip(
                      label: '${l10n.t('goalInbox')}: ${goal.queues.inbox.length}',
                      tone: CadenceChipTone.goal,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    CadenceButton(
                      label: 'Open Activity',
                      variant: CadenceButtonVariant.secondary,
                      onPressed: () =>
                          context.go('/goals/${goal.id}/activity'),
                    ),
                    if (goal.queues.pendingApprovalCount > 0)
                      CadenceButton(
                        label: l10n.t('goalApprovals'),
                        onPressed: () =>
                            context.go('/goals/${goal.id}/approvals'),
                      ),
                    if (goal.status == GoalStatus.done)
                      CadenceButton(
                        label: 'Summary',
                        onPressed: () =>
                            context.go('/goals/${goal.id}/summary'),
                      ),
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _TaskChecklistRow extends StatelessWidget {
  const _TaskChecklistRow({required this.task});

  final GoalTask task;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final (label, tone) = taskStatusBadge(task.status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: c.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Row(
        children: [
          Text(
            task.id,
            style: CadenceTypography.monoSm.copyWith(color: c.accent),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              task.title,
              style: CadenceTypography.bodySm.copyWith(color: c.onSurface),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (task.attempts > 1) ...[
            const SizedBox(width: 4),
            CadenceStatusChip(
              label: '×${task.attempts}',
              tone: CadenceChipTone.warning,
            ),
          ],
          if (task.assignedWorker != null) ...[
            const SizedBox(width: 4),
            WorkerBadgeChip(
              workerId: task.assignedWorker!,
              busy: task.status == GoalTaskStatus.inProgress,
            ),
          ],
          const SizedBox(width: 4),
          CadenceStatusChip(label: label, tone: tone),
        ],
      ),
    );
  }
}

class _CardTabBtn extends StatelessWidget {
  const _CardTabBtn({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? c.modeGoalContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
          border: Border.all(
            color: selected ? c.modeGoal : c.outlineVariant,
          ),
        ),
        child: Text(
          label,
          style: CadenceTypography.labelSm.copyWith(
            color: selected ? c.onModeGoalContainer : c.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// Accent-outlined **Supervisor** bubble (§1 & §16.3).
class SupervisorBubble extends StatelessWidget {
  const SupervisorBubble({
    super.key,
    required this.decisionLabel,
    required this.directive,
    this.reason,
  });

  final String decisionLabel;
  final String directive;
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.accent),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: CadenceStatusChip(
                  label: l10n.t('goalSupervisor'),
                  icon: Icons.hub_outlined,
                  tone: CadenceChipTone.primary,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  decisionLabel,
                  style: CadenceTypography.monoSm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.only(left: 10),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: c.accent, width: 2)),
            ),
            child: Text(
              directive,
              style: CadenceTypography.bodyMd.copyWith(color: c.onSurface),
            ),
          ),
          if (reason != null && reason!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              reason!,
              style: CadenceTypography.bodySm.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Independent **Verifier** verdict card (§1 & §16.4) matching Stitch
/// `card-verifier` with per-criterion evidence & collapsible adversarial notes.
class VerifierVerdictCard extends StatefulWidget {
  const VerifierVerdictCard({
    super.key,
    required this.taskId,
    required this.verdict,
  });

  final String taskId;
  final GoalVerdict verdict;

  @override
  State<VerifierVerdictCard> createState() => _VerifierVerdictCardState();
}

class _VerifierVerdictCardState extends State<VerifierVerdictCard> {
  bool _notesExpanded = false;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final v = widget.verdict;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.modeGoal),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: c.modeGoalContainer,
                  borderRadius: BorderRadius.circular(
                    CadenceSpacing.radiusDefault,
                  ),
                ),
                child: Icon(
                  Icons.verified_user_outlined,
                  size: 16,
                  color: c.onModeGoalContainer,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${l10n.t('goalVerifier')} · ${widget.taskId}',
                  style: CadenceTypography.titleSm.copyWith(color: c.onSurface),
                ),
              ),
              CadenceStatusChip(
                label: v.flaky
                    ? 'Flaky'
                    : (v.pass ? 'Passed' : 'Failed'),
                tone: v.flaky
                    ? CadenceChipTone.warning
                    : (v.pass
                          ? CadenceChipTone.success
                          : CadenceChipTone.error),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final item in v.items)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: c.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(
                  CadenceSpacing.radiusDefault,
                ),
                border: Border.all(color: c.outlineVariant),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    item.pass ? Icons.check_circle : Icons.cancel,
                    size: 17,
                    color: item.pass
                        ? c.onSuccessContainer
                        : c.onErrorContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.criterion,
                          style: CadenceTypography.labelSm.copyWith(
                            color: c.onSurface,
                          ),
                        ),
                        if (item.evidence.isNotEmpty)
                          Text(
                            item.evidence,
                            style: CadenceTypography.monoSm.copyWith(
                              color: c.onSurfaceVariant,
                              fontSize: 11,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (v.adversarialNotes.isNotEmpty) ...[
            InkWell(
              onTap: () => setState(() => _notesExpanded = !_notesExpanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Text(
                      'Adversarial notes',
                      style: CadenceTypography.labelSm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      _notesExpanded ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                      color: c.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
            if (_notesExpanded)
              Text(
                v.adversarialNotes,
                style: CadenceTypography.bodySm.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
          ],
        ],
      ),
    );
  }
}
