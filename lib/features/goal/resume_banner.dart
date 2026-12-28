import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/goal/step_journal.dart';

/// Normative **Resume banner** shown after unclean termination or update (Features A + L).
class GoalResumeBanner extends StatelessWidget {
  const GoalResumeBanner({
    super.key,
    required this.report,
    required this.onResume,
    required this.onReviewJournal,
    required this.onDiscard,
    this.isPostUpdate = false,
  });

  final RecoveryReport report;
  final VoidCallback onResume;
  final VoidCallback onReviewJournal;
  final VoidCallback onDiscard;
  final bool isPostUpdate;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final headline = isPostUpdate
        ? 'Resume interrupted goal? — ${report.inFlightTaskId ?? 'Goal'}, ${report.inFlightStepCount} step${report.inFlightStepCount == 1 ? '' : 's'} in flight'
        : report.bannerHeadline;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.warningContainer,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.warning),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.history_rounded, size: 19, color: c.onWarningContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  headline,
                  style: CadenceTypography.titleSm.copyWith(
                    color: c.onWarningContainer,
                  ),
                ),
              ),
            ],
          ),
          if (report.rolledBackFiles.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Rolled back partial write(s): ${report.rolledBackFiles.join(', ')}',
              style: CadenceTypography.monoSm.copyWith(
                color: c.onWarningContainer,
                fontSize: 11,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              CadenceButton(
                label: 'Resume',
                icon: Icons.play_arrow_rounded,
                onPressed: onResume,
              ),
              CadenceButton(
                label: 'Review journal',
                icon: Icons.receipt_long_outlined,
                variant: CadenceButtonVariant.secondary,
                onPressed: onReviewJournal,
              ),
              TextButton(
                onPressed: onDiscard,
                style: TextButton.styleFrom(
                  foregroundColor: c.onWarningContainer,
                ),
                child: const Text('Discard run'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
