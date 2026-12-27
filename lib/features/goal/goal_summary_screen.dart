import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import 'goal_chat_cards.dart';
import 'goal_controller.dart';
import 'goal_widgets.dart';

/// Stitch Screen 4: **Mobile Goal Summary** (`/goals/:id/summary`).
class GoalSummaryScreen extends ConsumerWidget {
  const GoalSummaryScreen({super.key, required this.goalId});

  final String goalId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final goalState = ref.watch(goalControllerProvider);
    final goal = goalState.goalById(goalId);

    if (goal == null) {
      return Center(
        child: CadenceStateCard(
          title: 'Goal summary unavailable',
          description: 'Return to Projects or Chat to select a Goal.',
          actions: [
            CadenceButton(
              label: l10n.t('commonBack'),
              onPressed: () => context.go('/projects'),
            ),
          ],
        ),
      );
    }

    final elapsedMin = (goal.completedAt ?? DateTime.now())
        .difference(goal.createdAt)
        .inMinutes;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Hero Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.success),
          ),
          child: Row(
            children: [
              GoalProgressRing(
                completed: goal.completedTaskCount,
                total: goal.totalTaskCount,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.t('goalReached'),
                      style: CadenceTypography.headlineMd.copyWith(
                        color: c.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      goal.goal,
                      style: CadenceTypography.bodySm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${elapsedMin < 1 ? '<1' : elapsedMin} min',
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSuccessContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 4-Card Stats Grid
        GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: 2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 2.1,
          children: [
            _StatTile(
              label: l10n.t('goalTasks'),
              value: '${goal.completedTaskCount}/${goal.totalTaskCount}',
            ),
            _StatTile(
              label: 'Files changed',
              value: '${goal.filesChanged.length}',
            ),
            _StatTile(
              label: l10n.t('usageTokens'),
              value: '${goal.tokenUsed}',
            ),
            _StatTile(
              label: l10n.t('goalAutoApproved'),
              value:
                  '${goal.autoApprovedCount} (${goal.tier1AutoApprovedCount} T1)',
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${goal.escalatedTasksCount} tasks escalated',
                style: CadenceTypography.labelLg.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final tier in const ['strong', 'mid', 'cheap', 'local'])
                    CadenceStatusChip(
                      label: '$tier: ${goal.tokensByTier[tier] ?? 0}',
                      tone: tier == 'local'
                          ? CadenceChipTone.success
                          : (tier == 'strong'
                                ? CadenceChipTone.warning
                                : CadenceChipTone.neutral),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        if (goal.finalChecklist != null)
          VerifierVerdictCard(
            taskId: 'FINAL',
            verdict: goal.finalChecklist!,
          ),

        const SizedBox(height: 12),
        CadenceButton(
          label: goalState.isExporting
              ? 'Exporting…'
              : l10n.t('goalExportLogs'),
          icon: Icons.folder_zip_outlined,
          onPressed: goalState.isExporting
              ? null
              : () async {
                  final path = await ref
                      .read(goalControllerProvider.notifier)
                      .exportLogsZip(goal.id);
                  if (context.mounted && path != null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Exported: $path')),
                    );
                  }
                },
        ),
        const SizedBox(height: 8),
        CadenceButton(
          label: l10n.t('goalAuditReview'),
          variant: CadenceButtonVariant.secondary,
          icon: Icons.verified_user_outlined,
          onPressed: () => context.go('/goals/${goal.id}/approvals'),
        ),
        const SizedBox(height: 8),
        CadenceButton(
          label: l10n.t('goalNewGoal'),
          variant: CadenceButtonVariant.secondary,
          icon: Icons.add,
          onPressed: () => context.go('/chat'),
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: CadenceTypography.labelSm.copyWith(
              color: c.onSurfaceVariant,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: CadenceTypography.monoMd.copyWith(color: c.onSurface),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
