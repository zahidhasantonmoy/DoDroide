import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/git/git_agent_tools.dart';

/// Stitch Screen: **PR #42** detail view (§13).
class PrDetailScreen extends StatelessWidget {
  const PrDetailScreen({
    super.key,
    required this.pr,
    this.onMerge,
    this.onOpenDiff,
  });

  final GitHubPullRequest pr;
  final VoidCallback? onMerge;
  final VoidCallback? onOpenDiff;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final ciTone = switch (pr.ciStatus) {
      'success' => CadenceChipTone.success,
      'failure' => CadenceChipTone.error,
      _ => CadenceChipTone.warning,
    };

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            CadenceStatusChip(
              label: '#${pr.number} · ${pr.state}',
              tone: pr.state == 'merged'
                  ? CadenceChipTone.goal
                  : CadenceChipTone.success,
            ),
            CadenceStatusChip(label: 'CI: ${pr.ciStatus}', tone: ciTone),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          pr.title,
          style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
        ),
        const SizedBox(height: 4),
        Text(
          '${pr.headBranch} → ${pr.baseBranch}',
          style: CadenceTypography.monoSm.copyWith(color: c.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Text(
            pr.body,
            style: CadenceTypography.bodyMd.copyWith(color: c.onSurface),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            CadenceStatusChip(
              label: '${pr.filesChanged} files',
              tone: CadenceChipTone.neutral,
            ),
            CadenceStatusChip(
              label: '+${pr.additions} −${pr.deletions}',
              tone: CadenceChipTone.neutral,
            ),
            CadenceStatusChip(
              label: '${pr.commentsCount} comments',
              tone: CadenceChipTone.neutral,
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (onMerge != null && pr.state == 'open')
          CadenceButton(label: 'Merge PR', icon: Icons.merge, onPressed: onMerge),
        if (onOpenDiff != null) ...[
          const SizedBox(height: 8),
          CadenceButton(
            label: 'Inspect diff',
            variant: CadenceButtonVariant.secondary,
            onPressed: onOpenDiff,
          ),
        ],
      ],
    );
  }
}
