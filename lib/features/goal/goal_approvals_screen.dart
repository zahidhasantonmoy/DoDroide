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

/// Stitch Screen 3: **Mobile Approvals & Audit Review** (`/goals/:id/approvals`).
class GoalApprovalsScreen extends ConsumerStatefulWidget {
  const GoalApprovalsScreen({super.key, required this.goalId});

  final String goalId;

  @override
  ConsumerState<GoalApprovalsScreen> createState() =>
      _GoalApprovalsScreenState();
}

class _GoalApprovalsScreenState extends ConsumerState<GoalApprovalsScreen> {
  String _filter = 'pending'; // pending | decided | auto

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final goalState = ref.watch(goalControllerProvider);
    final goal = goalState.goalById(widget.goalId);
    final items = goal?.queues.approval ?? const <GoalApprovalItem>[];

    final pending = items.where((a) => a.decision == null).toList();
    final decided = items.where((a) => a.decision != null).toList();
    final autoApproved = goalState.auditEntries
        .where((e) => e['auto_approved'] == true)
        .toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            IconButton(
              onPressed: () => context.go('/chat'),
              icon: Icon(Icons.arrow_back, color: c.onSurface),
            ),
            Expanded(
              child: Text(
                l10n.t('goalApprovals'),
                style: CadenceTypography.headlineMd.copyWith(
                  color: c.onSurface,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton.icon(
              onPressed: () => context.go('/settings/autopilot'),
              icon: const Icon(Icons.rule, size: 16),
              label: const Text('Rules'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            ChoiceChip(
              label: Text('Pending (${pending.length})'),
              selected: _filter == 'pending',
              onSelected: (_) => setState(() => _filter = 'pending'),
            ),
            ChoiceChip(
              label: Text('Decided (${decided.length})'),
              selected: _filter == 'decided',
              onSelected: (_) => setState(() => _filter = 'decided'),
            ),
            ChoiceChip(
              label: Text('${l10n.t('goalAutoApproved')} (${autoApproved.length})'),
              selected: _filter == 'auto',
              onSelected: (_) => setState(() => _filter = 'auto'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (_filter == 'pending') ...[
          if (pending.isEmpty)
            const CadenceStateCard(
              title: 'No pending approvals',
              description:
                  'Guarded Tier-1 and Tier-2 actions will appear here for review.',
              icon: Icons.verified_user_outlined,
            )
          else
            for (final item in pending)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _ApprovalCard(goalId: widget.goalId, item: item),
              ),
        ] else if (_filter == 'decided') ...[
          if (decided.isEmpty)
            const CadenceStateCard(
              title: 'No decided items yet',
              description: 'Approved and denied actions are logged here.',
            )
          else
            for (final item in decided)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: CadenceStateCard(
                  title: item.commandOrPath,
                  description: '${item.taskId} · ${item.decision}',
                  badgeLabel: item.decision,
                  badgeTone: item.decision == 'denied'
                      ? CadenceChipTone.error
                      : CadenceChipTone.success,
                ),
              ),
        ] else ...[
          if (autoApproved.isEmpty)
            const CadenceStateCard(
              title: 'No auto-approved actions recorded',
              description:
                  'Tier-1 actions auto-approved under Unattended Mode appear in audit.jsonl.',
            )
          else
            for (final entry in autoApproved)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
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
                      (entry['command'] ?? '').toString(),
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Risk ${entry['risk_score']} · ${entry['rule_matched']}',
                      style: CadenceTypography.bodySm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ],
    );
  }
}

class _ApprovalCard extends ConsumerWidget {
  const _ApprovalCard({required this.goalId, required this.item});

  final String goalId;
  final GoalApprovalItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final isTier2 = item.tier == ApprovalTier.tier2HardStop;
    final notifier = ref.read(goalControllerProvider.notifier);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isTier2 ? c.errorContainer : c.warningContainer,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: isTier2 ? c.error : c.warning),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isTier2 ? Icons.gpp_bad_outlined : Icons.verified_user_outlined,
                size: 20,
                color: isTier2 ? c.onErrorContainer : c.onWarningContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isTier2
                      ? l10n.t('goalHardStop')
                      : '${item.taskId} · Tier-1 Approval',
                  style: CadenceTypography.titleSm.copyWith(
                    color: isTier2 ? c.onErrorContainer : c.onWarningContainer,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              WorkerBadgeChip(workerId: item.requestedBy),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
              border: Border.all(color: c.outlineVariant),
            ),
            child: Text(
              item.commandOrPath,
              style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
            ),
          ),
          const SizedBox(height: 10),
          RiskScoreMeter(score: item.riskScore),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: CadenceButton(
                  label: l10n.t('commonDeny'),
                  variant: CadenceButtonVariant.secondary,
                  onPressed: () => notifier.resolveApproval(
                    goalId: goalId,
                    approvalId: item.id,
                    approved: false,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: CadenceButton(
                  label: l10n.t('commonApprove'),
                  onPressed: () => notifier.resolveApproval(
                    goalId: goalId,
                    approvalId: item.id,
                    approved: true,
                  ),
                ),
              ),
            ],
          ),
          if (!isTier2) ...[
            const SizedBox(height: 6),
            TextButton(
              onPressed: () => notifier.resolveApproval(
                goalId: goalId,
                approvalId: item.id,
                approved: true,
                allowSimilar: true,
              ),
              child: Text(
                l10n.t('goalApproveAllSimilar'),
                style: CadenceTypography.labelSm.copyWith(
                  color: c.onWarningContainer,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
