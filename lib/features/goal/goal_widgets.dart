import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/goal/goal_models.dart';

/// 56x56 circular progress ring matching Stitch `progress-ring-goal` (`#2D333B`
/// track + `#7C3AED` violet arc + mono `"3/7"` label).
class GoalProgressRing extends StatelessWidget {
  const GoalProgressRing({
    super.key,
    required this.completed,
    required this.total,
    this.size = 56,
    this.strokeWidth = 5,
  });

  final int completed;
  final int total;
  final double size;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final ratio = total <= 0 ? 0.0 : (completed / total).clamp(0.0, 1.0);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size.square(size),
            painter: _RingPainter(
              progress: ratio,
              trackColor: c.surfaceContainerHighest,
              arcColor: c.modeGoal,
              strokeWidth: strokeWidth,
            ),
          ),
          Text(
            '$completed/$total',
            style: CadenceTypography.monoSm.copyWith(
              color: c.onSurface,
              fontSize: size < 48 ? 10.5 : 12,
            ),
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.trackColor,
    required this.arcColor,
    required this.strokeWidth,
  });

  final double progress;
  final Color trackColor;
  final Color arcColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress > 0) {
      final arcPaint = Paint()
        ..color = arcColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        rect,
        -math.pi / 2,
        2 * math.pi * progress,
        false,
        arcPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress ||
      old.trackColor != trackColor ||
      old.arcColor != arcColor;
}

/// 3-band deterministic Risk Score meter (0 Low / 50 Med / 100 High) matching
/// Stitch `card-risk-meter`.
class RiskScoreMeter extends StatelessWidget {
  const RiskScoreMeter({super.key, required this.score});

  final int score;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final clamped = score.clamp(0, 100);
    final (bandLabel, bandColor) = clamped >= 70
        ? ('High', c.onErrorContainer)
        : (clamped >= 35
              ? ('Moderate', c.onWarningContainer)
              : ('Low', c.onSuccessContainer));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                'Risk score',
                style: CadenceTypography.labelSm.copyWith(
                  color: c.onSurfaceVariant,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '$clamped / 100 · $bandLabel',
                style: CadenceTypography.monoSm.copyWith(color: bandColor),
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            final markerLeft = ((clamped / 100) * (constraints.maxWidth - 4))
                .clamp(0.0, constraints.maxWidth - 4);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  height: 8,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      CadenceSpacing.radiusFull,
                    ),
                    border: Border.all(color: c.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      Expanded(child: Container(color: c.success)),
                      Expanded(child: Container(color: c.warning)),
                      Expanded(child: Container(color: c.error)),
                    ],
                  ),
                ),
                Positioned(
                  left: markerLeft,
                  top: -2,
                  child: Container(
                    width: 4,
                    height: 12,
                    decoration: BoxDecoration(
                      color: c.onSurface,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                '0 Low',
                style: CadenceTypography.monoSm.copyWith(
                  color: c.onSurfaceVariant,
                  fontSize: 10.5,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Flexible(
              child: Text(
                '50 Med',
                style: CadenceTypography.monoSm.copyWith(
                  color: c.onSurfaceVariant,
                  fontSize: 10.5,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Flexible(
              child: Text(
                '100 High',
                style: CadenceTypography.monoSm.copyWith(
                  color: c.onSurfaceVariant,
                  fontSize: 10.5,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Compact pill showing worker assignment (`W1`, `W2`, `W3`).
class WorkerBadgeChip extends StatelessWidget {
  const WorkerBadgeChip({
    super.key,
    required this.workerId,
    this.busy = false,
  });

  final String workerId;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return CadenceStatusChip(
      label: workerId,
      showDot: busy,
      tone: busy ? CadenceChipTone.goal : CadenceChipTone.neutral,
    );
  }
}

/// Helper converting [GoalStatus] to a localized tone + label pair.
(String label, CadenceChipTone tone) goalStatusBadge(GoalStatus status) =>
    switch (status) {
      GoalStatus.running => ('Running', CadenceChipTone.goal),
      GoalStatus.paused => ('Paused', CadenceChipTone.neutral),
      GoalStatus.blocked => ('Blocked', CadenceChipTone.warning),
      GoalStatus.done => ('Done', CadenceChipTone.success),
      GoalStatus.failed => ('Failed', CadenceChipTone.error),
    };

(String label, CadenceChipTone tone) taskStatusBadge(GoalTaskStatus status) =>
    switch (status) {
      GoalTaskStatus.pending => ('Pending', CadenceChipTone.neutral),
      GoalTaskStatus.ready => ('Ready', CadenceChipTone.plan),
      GoalTaskStatus.inProgress => ('In progress', CadenceChipTone.build),
      GoalTaskStatus.inReview => ('In review', CadenceChipTone.goal),
      GoalTaskStatus.done => ('Done', CadenceChipTone.success),
      GoalTaskStatus.failed => ('Failed', CadenceChipTone.error),
      GoalTaskStatus.blocked => ('Blocked', CadenceChipTone.warning),
    };
