import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/agent_loop.dart';
import '../chat/chat_controller.dart';
import 'plan_controller.dart';
import 'plan_models.dart';

class PlanScreen extends ConsumerWidget {
  const PlanScreen({super.key});

  Future<void> _startOrResumeBuild(BuildContext context, WidgetRef ref) async {
    final chat = ref.read(chatControllerProvider.notifier);
    chat.setMode(AgentMode.fast);
    await ref
        .read(planControllerProvider.notifier)
        .runBuild(
          runner: (phase, {failureContext}) async {
            final taskList = phase.tasks.map((t) => '- ${t.title}').join('\n');
            final fixPrefix =
                failureContext != null && failureContext.isNotEmpty
                ? 'Previous verification failed:\n$failureContext\nFix it and re-verify.\n\n'
                : '';
            await chat.sendMessage(
              '${fixPrefix}Implement Phase "${phase.title}":\n$taskList\n\nVerification: ${phase.verification}',
            );
            final lastMsgs = ref.read(chatControllerProvider).messages;
            final lastText = lastMsgs.isNotEmpty ? lastMsgs.last.text : '';
            final hasErr = lastText.toLowerCase().startsWith('error:');
            return (
              passed: !hasErr,
              report: lastText.isEmpty ? 'Phase completed.' : lastText,
            );
          },
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final plan = ref.watch(planControllerProvider);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Back',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: () {
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go('/chat');
                }
              },
              icon: Icon(Icons.arrow_back, color: c.onSurface),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                plan?.title ?? 'Plans & Build',
                style: CadenceTypography.headlineMd.copyWith(
                  color: c.onSurface,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (plan == null)
          CadenceStateCard(
            title: 'No active plan',
            description:
                'Switch Chat to Plan mode and ask DoDroide to plan a feature. Structured phase cards will appear here for sequential Build & verification.',
            icon: Icons.checklist_outlined,
            actions: [
              CadenceButton(
                label: 'Open Chat in Plan mode',
                icon: Icons.smart_toy_outlined,
                onPressed: () {
                  ref
                      .read(chatControllerProvider.notifier)
                      .setMode(AgentMode.planning);
                  context.go('/chat');
                },
              ),
            ],
          )
        else ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!plan.isBuilding && !plan.isComplete)
                CadenceButton(
                  label: plan.currentPhaseIndex > 0
                      ? 'Resume (Phase ${plan.currentPhaseIndex + 1})'
                      : 'Build',
                  icon: Icons.play_arrow,
                  onPressed: () => _startOrResumeBuild(context, ref),
                ),
              if (plan.isBuilding)
                CadenceButton(
                  label: 'Pause',
                  icon: Icons.pause,
                  variant: CadenceButtonVariant.secondary,
                  onPressed: () =>
                      ref.read(planControllerProvider.notifier).pauseBuild(),
                ),
              if (plan.isBuilding || plan.isPaused)
                CadenceButton(
                  label: 'Stop',
                  icon: Icons.stop,
                  variant: CadenceButtonVariant.destructive,
                  onPressed: () =>
                      ref.read(planControllerProvider.notifier).stopBuild(),
                ),
              CadenceStatusChip(
                label: plan.isComplete
                    ? 'Completed'
                    : (plan.isBuilding
                          ? 'Building…'
                          : (plan.isPaused ? 'Paused' : 'Ready')),
                tone: plan.isComplete
                    ? CadenceChipTone.success
                    : (plan.failedPhase != null
                          ? CadenceChipTone.error
                          : CadenceChipTone.primary),
              ),
            ],
          ),
          const SizedBox(height: 14),
          for (var i = 0; i < plan.phases.length; i++)
            _PhaseCard(
              index: i,
              phase: plan.phases[i],
              onFix: () => _startOrResumeBuild(context, ref),
            ),
        ],
      ],
    );
  }
}

class _PhaseCard extends ConsumerWidget {
  const _PhaseCard({
    required this.index,
    required this.phase,
    required this.onFix,
  });

  final int index;
  final PlanPhase phase;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final (label, tone) = switch (phase.status) {
      PlanPhaseStatus.pending => ('Pending', CadenceChipTone.neutral),
      PlanPhaseStatus.running => ('Running', CadenceChipTone.primary),
      PlanPhaseStatus.passed => ('Passed', CadenceChipTone.success),
      PlanPhaseStatus.failed => ('Failed', CadenceChipTone.error),
      PlanPhaseStatus.skipped => ('Skipped', CadenceChipTone.warning),
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: c.surfaceContainer,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(
          color: phase.status == PlanPhaseStatus.failed
              ? c.error
              : (phase.status == PlanPhaseStatus.running
                    ? c.primary
                    : c.outlineVariant),
        ),
      ),
      child: ExpansionTile(
        initiallyExpanded:
            phase.status == PlanPhaseStatus.running ||
            phase.status == PlanPhaseStatus.failed ||
            index == 0,
        title: Row(
          children: [
            Expanded(
              child: Text(
                'Phase ${index + 1}: ${phase.title}',
                style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
              ),
            ),
            CadenceStatusChip(label: label, tone: tone),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        children: [
          for (final task in phase.tasks)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: task.done,
              title: Text(
                task.title,
                style: CadenceTypography.bodyMd.copyWith(color: c.onSurface),
              ),
              onChanged: (_) => ref
                  .read(planControllerProvider.notifier)
                  .toggleTask(phase.id, task.id),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Verify: ${phase.verification}',
              style: CadenceTypography.monoSm.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
          ),
          if (phase.report != null && phase.report!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                phase.report!,
                style: CadenceTypography.monoSm.copyWith(
                  color: phase.status == PlanPhaseStatus.failed
                      ? c.error
                      : c.success,
                ),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          if (phase.status == PlanPhaseStatus.failed) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                CadenceButton(
                  label: 'Fix',
                  icon: Icons.auto_fix_high,
                  onPressed: onFix,
                ),
                CadenceButton(
                  label: 'Skip',
                  variant: CadenceButtonVariant.secondary,
                  onPressed: () => ref
                      .read(planControllerProvider.notifier)
                      .skipFailedPhase(),
                ),
                CadenceButton(
                  label: 'Stop',
                  variant: CadenceButtonVariant.destructive,
                  onPressed: () =>
                      ref.read(planControllerProvider.notifier).stopBuild(),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
