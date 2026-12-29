import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/router/cost_guardrail.dart';

/// Stitch Screen: **DoDroide — Goal Cost Guardrail** (`spend meter`, §G).
class SpendMeterWidget extends StatelessWidget {
  const SpendMeterWidget({
    super.key,
    required this.tokensUsed,
    required this.tokenBudget,
    required this.costStatus,
    this.tokensByRole = const {},
    this.onResumeHigherCap,
    this.onKeepPaused,
  });

  final int tokensUsed;
  final int tokenBudget;
  final CostStatus costStatus;
  final Map<String, int> tokensByRole;
  final VoidCallback? onResumeHigherCap;
  final VoidCallback? onKeepPaused;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final tokenRatio = tokenBudget <= 0
        ? 0.0
        : (tokensUsed / tokenBudget).clamp(0.0, 1.0);
    final tokenPct = (tokenRatio * 100).round();
    final costRatio = costStatus.goalRatio;
    final costPct = (costRatio * 100).round();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
        border: Border.all(
          color: costStatus.shouldPause ? c.warning : c.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Bar 1: Tokens
          Row(
            children: [
              Expanded(
                child: Text(
                  'tokens ${tokensUsed ~/ 1000}k / ${tokenBudget ~/ 1000}k',
                  style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                '$tokenPct%',
                style: CadenceTypography.monoSm.copyWith(
                  color: c.onModeGoalContainer,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: tokenRatio,
              minHeight: 7,
              backgroundColor: c.surfaceContainerHighest,
              valueColor: AlwaysStoppedAnimation<Color>(c.modeGoal),
            ),
          ),
          const SizedBox(height: 10),
          // Bar 2: Estimated Cost with 80% warning tick
          Row(
            children: [
              Expanded(
                child: Text(
                  costStatus.perGoalCapUsd > 0
                      ? 'est. cost ${costStatus.displayCostLabel} / \$${costStatus.perGoalCapUsd.toStringAsFixed(2)} cap'
                      : 'est. cost ${costStatus.displayCostLabel}',
                  style: CadenceTypography.monoSm.copyWith(
                    color: costStatus.isWarning
                        ? c.onWarningContainer
                        : c.onSurfaceVariant,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (costStatus.perGoalCapUsd > 0)
                Text(
                  '$costPct%',
                  style: CadenceTypography.monoSm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          LayoutBuilder(
            builder: (context, constraints) {
              return Stack(
                children: [
                  Container(
                    height: 9,
                    decoration: BoxDecoration(
                      color: c.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  FractionallySizedBox(
                    widthFactor: costRatio,
                    child: Container(
                      height: 9,
                      decoration: BoxDecoration(
                        color: c.warning,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                  if (costStatus.perGoalCapUsd > 0)
                    Positioned(
                      left: (constraints.maxWidth * 0.80).clamp(
                        0.0,
                        constraints.maxWidth - 2,
                      ),
                      top: 0,
                      bottom: 0,
                      child: Container(width: 2, color: c.onWarningContainer),
                    ),
                ],
              );
            },
          ),
          if (costStatus.perGoalCapUsd > 0)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '80% warn',
                  style: CadenceTypography.monoSm.copyWith(
                    fontSize: 10,
                    color: c.onWarningContainer,
                  ),
                ),
              ),
            ),
          if (tokensByRole.isNotEmpty) ...[
            const Divider(height: 14),
            Text(
              tokensByRole.entries
                  .map((e) => '${e.key} ${e.value ~/ 1000}k')
                  .join(' · '),
              style: CadenceTypography.monoSm.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
          ],
          if (costStatus.shouldPause) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: c.warningContainer,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
                border: Border.all(color: c.warning),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Cost cap reached — \$${costStatus.perGoalCapUsd.toStringAsFixed(2)}',
                    style: CadenceTypography.titleSm.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (onResumeHigherCap != null)
                    CadenceButton(
                      label: 'Resume with higher cap',
                      onPressed: onResumeHigherCap,
                    ),
                  if (onKeepPaused != null) ...[
                    const SizedBox(height: 6),
                    CadenceButton(
                      label: 'Keep paused',
                      variant: CadenceButtonVariant.secondary,
                      onPressed: onKeepPaused,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
