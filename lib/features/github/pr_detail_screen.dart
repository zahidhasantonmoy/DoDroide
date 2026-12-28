import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../core/widgets/hardening_widgets.dart';
import '../../engine/git/git_agent_tools.dart';
import '../../engine/github/ci_round_trip_service.dart';

/// Stitch Screen: **PR #42 (Live CI)** detail view (§13, Feature I).
class PrDetailScreen extends StatefulWidget {
  const PrDetailScreen({
    super.key,
    required this.pr,
    this.checks = const [],
    this.autoFixEnabled = false,
    this.onToggleAutoFix,
    this.onFixWithAgent,
    this.onMerge,
    this.onOpenDiff,
  });

  final GitHubPullRequest pr;
  final List<CiCheckRun> checks;
  final bool autoFixEnabled;
  final ValueChanged<bool>? onToggleAutoFix;
  final ValueChanged<CiCheckRun>? onFixWithAgent;
  final VoidCallback? onMerge;
  final VoidCallback? onOpenDiff;

  @override
  State<PrDetailScreen> createState() => _PrDetailScreenState();
}

class _PrDetailScreenState extends State<PrDetailScreen> {
  late bool _autoFix = widget.autoFixEnabled;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final pr = widget.pr;
    final ciTone = switch (pr.ciStatus) {
      'success' => CadenceChipTone.success,
      'failure' => CadenceChipTone.error,
      _ => CadenceChipTone.warning,
    };

    CiCheckRun? failing;
    for (final run in widget.checks) {
      if (run.status == CiCheckStatus.failed) {
        failing = run;
        break;
      }
    }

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
        const SizedBox(height: 12),
        if (widget.checks.isNotEmpty) ...[
          Text(
            'Checks',
            style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
          ),
          const SizedBox(height: 8),
          for (final run in widget.checks) ...[
            Container(
              padding: const EdgeInsets.all(10),
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
                border: Border.all(color: c.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: switch (run.status) {
                            CiCheckStatus.passed => c.onSuccessContainer,
                            CiCheckStatus.failed => c.onErrorContainer,
                            CiCheckStatus.inProgress => c.modePlan,
                            CiCheckStatus.queued => c.onWarningContainer,
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${run.name} — ${run.status.name}',
                          style: CadenceTypography.bodyMd.copyWith(color: c.onSurface),
                        ),
                      ),
                      if (run.durationLabel.isNotEmpty)
                        CadenceStatusChip(
                          label: run.durationLabel,
                          tone: CadenceChipTone.neutral,
                        ),
                    ],
                  ),
                  if (run.redactedLogTail != null &&
                      run.redactedLogTail!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    CiLogBlock(
                      logText: run.redactedLogTail!,
                      initiallyExpanded: run.status == CiCheckStatus.failed,
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (failing != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                border: Border.all(color: c.primary),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Fix with agent',
                    style: CadenceTypography.titleSm.copyWith(color: c.onSurface),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Creates a repair task with this redacted log as evidence.',
                    style: CadenceTypography.bodySm.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-fix future failures'),
                    value: _autoFix,
                    onChanged: (v) {
                      setState(() => _autoFix = v);
                      widget.onToggleAutoFix?.call(v);
                    },
                  ),
                  CadenceButton(
                    label: 'Run now',
                    icon: Icons.auto_fix_high,
                    onPressed: widget.onFixWithAgent == null
                        ? null
                        : () => widget.onFixWithAgent!(failing!),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            'polling checks · every 30s · stops in 28 min',
            style: CadenceTypography.monoSm.copyWith(
              color: c.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 12),
        ],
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
        if (onMergeAvailable(pr))
          CadenceButton(
            label: 'Merge PR',
            icon: Icons.merge,
            onPressed: widget.onMerge,
          ),
        if (widget.onOpenDiff != null) ...[
          const SizedBox(height: 8),
          CadenceButton(
            label: 'Inspect diff',
            variant: CadenceButtonVariant.secondary,
            onPressed: widget.onOpenDiff,
          ),
        ],
      ],
    );
  }

  bool onMergeAvailable(GitHubPullRequest pr) =>
      widget.onMerge != null && pr.state == 'open';
}
