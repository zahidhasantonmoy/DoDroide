import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/trust/checkpoint_manager.dart';

/// Stitch Screen: **Mobile Checkpoints** timeline UI (§5).
class CheckpointsScreen extends StatelessWidget {
  const CheckpointsScreen({
    super.key,
    required this.checkpoints,
    this.onUndoToHere,
    this.onUndoLastAction,
  });

  final List<CheckpointRecord> checkpoints;
  final ValueChanged<CheckpointRecord>? onUndoToHere;
  final VoidCallback? onUndoLastAction;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Checkpoints',
                style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
              ),
            ),
            if (onUndoLastAction != null && checkpoints.isNotEmpty)
              CadenceButton(
                label: 'Undo last',
                icon: Icons.undo,
                variant: CadenceButtonVariant.secondary,
                onPressed: onUndoLastAction,
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (checkpoints.isEmpty)
          const CadenceStateCard(
            title: 'No checkpoints yet',
            description: 'Checkpoints are created before every mutating action.',
          )
        else
          for (final cp in checkpoints.reversed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                  border: Border.all(
                    color: cp.isRollbackPoint ? c.warning : c.outlineVariant,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${cp.taskId} · ${cp.stepLabel}',
                            style: CadenceTypography.titleSm.copyWith(
                              color: c.onSurface,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (cp.tokenDelta > 0)
                          CadenceStatusChip(
                            label: '+${cp.tokenDelta} tok',
                            tone: CadenceChipTone.neutral,
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      cp.filesTouched.join(', '),
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    if (onUndoToHere != null) ...[
                      const SizedBox(height: 8),
                      CadenceButton(
                        label: 'Undo to here',
                        variant: CadenceButtonVariant.secondary,
                        onPressed: () => onUndoToHere!(cp),
                      ),
                    ],
                  ],
                ),
              ),
            ),
      ],
    );
  }
}
