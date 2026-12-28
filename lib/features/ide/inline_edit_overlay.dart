import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/editor/inline_edit_service.dart';

/// Stitch Screen: **Mobile Code Editor (AI Inline Edit)** overlay (§8).
class InlineEditOverlay extends StatelessWidget {
  const InlineEditOverlay({
    super.key,
    required this.entry,
    required this.onAccept,
    required this.onRetry,
    required this.onReject,
  });

  final InlineEditEntry entry;
  final VoidCallback onAccept;
  final VoidCallback onRetry;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.primary),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              const CadenceStatusChip(
                label: 'Inline Edit',
                icon: Icons.auto_fix_high,
                tone: CadenceChipTone.primary,
              ),
              Text(
                entry.instruction,
                style: CadenceTypography.bodySm.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: c.errorContainer,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
            ),
            child: Text(
              '- ${entry.originalSelection}',
              style: CadenceTypography.monoSm.copyWith(
                color: c.onErrorContainer,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: c.successContainer,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
            ),
            child: Text(
              '+ ${entry.replacement}',
              style: CadenceTypography.monoSm.copyWith(
                color: c.onSuccessContainer,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              CadenceButton(label: 'Accept', onPressed: onAccept),
              CadenceButton(
                label: 'Retry',
                variant: CadenceButtonVariant.secondary,
                onPressed: onRetry,
              ),
              CadenceButton(
                label: 'Reject',
                variant: CadenceButtonVariant.secondary,
                onPressed: onReject,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
