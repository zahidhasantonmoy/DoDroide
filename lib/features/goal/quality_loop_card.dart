import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/quality/quality_loop.dart';

/// Stitch Screen: **Mobile Chat (Quality Loop)** card (§1).
class QualityLoopCard extends StatelessWidget {
  const QualityLoopCard({
    super.key,
    required this.result,
    required this.maxRounds,
    required this.onKeepFixing,
    required this.onAcceptWithWarnings,
    required this.onRollback,
  });

  final QualityRunResult result;
  final int maxRounds;
  final VoidCallback onKeepFixing;
  final VoidCallback onAcceptWithWarnings;
  final VoidCallback onRollback;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final passed = result.passed;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: passed ? c.success : c.error),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              CadenceStatusChip(
                label: passed
                    ? 'Quality · Green'
                    : 'Quality · Red ${result.round}/$maxRounds',
                icon: passed ? Icons.check_circle : Icons.error_outline,
                tone: passed ? CadenceChipTone.success : CadenceChipTone.error,
              ),
              if (result.errors.isNotEmpty)
                CadenceStatusChip(
                  label: '${result.errors.length} error(s)',
                  tone: CadenceChipTone.error,
                ),
            ],
          ),
          if (!passed && result.errors.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              constraints: const BoxConstraints(maxHeight: 160),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: c.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
                border: Border.all(color: c.outlineVariant),
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final err in result.errors.take(12))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          err.format(),
                          style: CadenceTypography.monoSm.copyWith(
                            color: c.onErrorContainer,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (!passed) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                CadenceButton(label: 'Keep fixing', onPressed: onKeepFixing),
                CadenceButton(
                  label: 'Accept with warnings',
                  variant: CadenceButtonVariant.secondary,
                  onPressed: onAcceptWithWarnings,
                ),
                CadenceButton(
                  label: 'Rollback',
                  variant: CadenceButtonVariant.secondary,
                  onPressed: onRollback,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
