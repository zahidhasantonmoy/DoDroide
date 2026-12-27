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

/// Stitch Screen 2: **Mobile Goal Activity** (`/goals/:id/activity`).
class GoalActivityScreen extends ConsumerStatefulWidget {
  const GoalActivityScreen({super.key, required this.goalId});

  final String goalId;

  @override
  ConsumerState<GoalActivityScreen> createState() => _GoalActivityScreenState();
}

class _GoalActivityScreenState extends ConsumerState<GoalActivityScreen> {
  String _actorFilter = 'All';

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final goalState = ref.watch(goalControllerProvider);
    final goal = goalState.goalById(widget.goalId);

    if (goal == null) {
      return Center(
        child: CadenceStateCard(
          title: 'Goal not found',
          description: 'Select or start a Goal from Projects or Chat.',
          actions: [
            CadenceButton(
              label: l10n.t('commonBack'),
              onPressed: () => context.go('/projects'),
            ),
          ],
        ),
      );
    }

    final workers = goal.workers.isNotEmpty
        ? goal.workers
        : [
            GoalWorkerState(
              id: 'W1',
              branch: 'goal/${goal.id}/w1',
            ),
            GoalWorkerState(
              id: 'W2',
              branch: 'goal/${goal.id}/w2',
            ),
          ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Header
        Row(
          children: [
            IconButton(
              onPressed: () => context.go('/chat'),
              icon: Icon(Icons.arrow_back, color: c.onSurface),
            ),
            Expanded(
              child: Text(
                goal.goal,
                style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            TextButton(
              onPressed: () =>
                  ref.read(goalControllerProvider.notifier).pauseGoal(goal.id),
              child: Text(l10n.t('goalPause')),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Side-by-side Worker Cards (W1 | W2)
        Row(
          children: [
            for (var i = 0; i < workers.take(2).length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: _WorkerCard(worker: workers[i])),
            ],
          ],
        ),
        const SizedBox(height: 12),

        // Merge Queue Strip
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Row(
            children: [
              Icon(Icons.merge_type, size: 18, color: c.modeGoal),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  l10n.t('goalMergeQueue'),
                  style: CadenceTypography.titleSm.copyWith(color: c.onSurface),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Sequential · ${goal.baseBranch}',
                  style: CadenceTypography.monoSm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 4 Collapsible Queue Sections
        _QueueSection(
          icon: Icons.playlist_add_check,
          title: l10n.t('goalReady'),
          count: goal.queues.ready.length,
          children: goal.queues.ready
              .map((id) => Text(id, style: CadenceTypography.monoSm))
              .toList(),
        ),
        const SizedBox(height: 8),
        _QueueSection(
          icon: Icons.verified_user_outlined,
          title: l10n.t('goalApprovals'),
          count: goal.queues.pendingApprovalCount,
          onHeaderTap: () => context.go('/goals/${goal.id}/approvals'),
          children: goal.queues.approval
              .where((a) => a.decision == null)
              .map(
                (a) => Text(
                  '${a.taskId} · ${a.commandOrPath} (risk ${a.riskScore})',
                  style: CadenceTypography.monoSm,
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 8),
        _QueueSection(
          icon: Icons.replay,
          title: l10n.t('goalRetry'),
          count: goal.queues.retry.length,
          children: goal.queues.retry
              .map(
                (r) => Text(
                  '${r.taskId} attempt #${r.attempt} · ${r.reason}',
                  style: CadenceTypography.monoSm,
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 8),
        _QueueSection(
          icon: Icons.inbox_outlined,
          title: l10n.t('goalInbox'),
          count: goal.queues.inbox.length,
          children: goal.queues.inbox
              .map(
                (m) => Text(
                  '[${m.classification.name}${m.urgent ? '!' : ''}] ${m.message}',
                  style: CadenceTypography.bodySm,
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 14),

        // Filter Chips
        Wrap(
          spacing: 6,
          children: [
            for (final f in ['All', 'Workers', 'Supervisor', 'Verifier'])
              ChoiceChip(
                label: Text(f),
                selected: _actorFilter == f,
                onSelected: (_) => setState(() => _actorFilter = f),
              ),
          ],
        ),
        const SizedBox(height: 12),

        // Goal Journal Preview Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.edit_note,
                    size: 18,
                    color: c.onModeGoalContainer,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    l10n.t('goalJournal'),
                    style: CadenceTypography.titleSm.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                goalState.journalText.trim().isEmpty
                    ? 'Shared blackboard memory for Workers and Verifier.'
                    : goalState.journalText.trim(),
                style: CadenceTypography.monoSm.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _WorkerCard extends StatelessWidget {
  const _WorkerCard({required this.worker});

  final GoalWorkerState worker;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final busy = worker.status == GoalWorkerStatus.busy;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: busy ? c.modeGoal : c.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: WorkerBadgeChip(workerId: worker.id, busy: busy),
              ),
              const SizedBox(width: 6),
              Text(
                worker.status.name,
                style: CadenceTypography.labelSm.copyWith(
                  color: c.onSurfaceVariant,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            worker.currentTask ?? 'Idle',
            style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
          ),
          const SizedBox(height: 4),
          Text(
            '${worker.tokensUsed} tok · ${worker.branch.split('/').last}',
            style: CadenceTypography.monoSm.copyWith(
              color: c.onSurfaceVariant,
              fontSize: 11,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _QueueSection extends StatefulWidget {
  const _QueueSection({
    required this.icon,
    required this.title,
    required this.count,
    required this.children,
    this.onHeaderTap,
  });

  final IconData icon;
  final String title;
  final int count;
  final List<Widget> children;
  final VoidCallback? onHeaderTap;

  @override
  State<_QueueSection> createState() => _QueueSectionState();
}

class _QueueSectionState extends State<_QueueSection> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: widget.onHeaderTap ??
                () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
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
                      widget.icon,
                      size: 16,
                      color: c.onModeGoalContainer,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: CadenceTypography.titleSm.copyWith(
                        color: c.onSurface,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  CadenceStatusChip(
                    label: '${widget.count}',
                    tone: CadenceChipTone.neutral,
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: c.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded && widget.children.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final child in widget.children)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: child,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
