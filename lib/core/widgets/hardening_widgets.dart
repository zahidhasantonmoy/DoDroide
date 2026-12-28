import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/cadence_theme.dart';
import '../theme/cadence_typography.dart';
import 'cadence_widgets.dart';

/// Real-World Hardening design-system addendum widgets matching `DESIGN.md`.
///
/// All components strictly use `CadenceColors` (`context.cadence`),
/// `CadenceTypography`, and `CadenceSpacing` tokens (dark-first, hairline
/// borders, flat tonal layers).

// 1. OEM instruction card -----------------------------------------------------

class OemInstructionCard extends StatelessWidget {
  const OemInstructionCard({
    super.key,
    required this.stepNumber,
    required this.title,
    this.subtitle,
    this.brandChip,
    this.actionLabel = 'Open settings',
    this.onAction,
    this.passed,
    this.illustrationPlaceholder,
  });

  final int stepNumber;
  final String title;
  final String? subtitle;
  final String? brandChip;
  final String actionLabel;
  final VoidCallback? onAction;

  /// `true` = green pass dot, `false` = amber pending dot, `null` = neutral.
  final bool? passed;
  final String? illustrationPlaceholder;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final dotColor = switch (passed) {
      true => c.onSuccessContainer,
      false => c.onWarningContainer,
      null => c.onSurfaceVariant,
    };
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(
          color: passed == true
              ? c.success.withValues(alpha: 0.6)
              : c.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: c.primaryContainer,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
                  border: Border.all(color: c.primary),
                ),
                child: Text(
                  '$stepNumber',
                  style: CadenceTypography.labelSm.copyWith(
                    color: c.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: CadenceTypography.titleSm.copyWith(
                    color: c.onSurface,
                  ),
                ),
              ),
              if (brandChip != null) ...[
                const SizedBox(width: 6),
                CadenceStatusChip(
                  label: brandChip!,
                  tone: CadenceChipTone.neutral,
                ),
              ],
              const SizedBox(width: 6),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(left: 36),
              child: Text(
                subtitle!,
                style: CadenceTypography.bodySm.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ),
          ],
          if (illustrationPlaceholder != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              decoration: BoxDecoration(
                color: c.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
                border: Border.all(color: c.outlineVariant),
              ),
              child: Row(
                children: [
                  Icon(Icons.swipe_down_outlined, size: 18, color: c.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      illustrationPlaceholder!,
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (onAction != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: CadenceButton(
                label: actionLabel,
                icon: Icons.open_in_new,
                variant: passed == true
                    ? CadenceButtonVariant.secondary
                    : CadenceButtonVariant.primary,
                onPressed: onAction,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// 2. Conflict dialog card -----------------------------------------------------

class ConflictDialogCard extends StatelessWidget {
  const ConflictDialogCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.leftLabel,
    required this.leftExcerpt,
    required this.rightLabel,
    required this.rightExcerpt,
    this.overlapNote,
    this.onMergeAttempt,
    this.onLoadLatest,
    this.onOverwrite,
    this.onCancel,
    this.resultBanner,
  });

  final String title;
  final String subtitle;
  final String leftLabel;
  final String leftExcerpt;
  final String rightLabel;
  final String rightExcerpt;
  final String? overlapNote;
  final VoidCallback? onMergeAttempt;
  final VoidCallback? onLoadLatest;
  final VoidCallback? onOverwrite;
  final VoidCallback? onCancel;
  final String? resultBanner;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.warning),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.merge_type, size: 20, color: c.onWarningContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _ConflictVersionBlock(
                  label: leftLabel,
                  code: leftExcerpt,
                  highlightAmber: overlapNote != null,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ConflictVersionBlock(
                  label: rightLabel,
                  code: rightExcerpt,
                  highlightAmber: overlapNote != null,
                ),
              ),
            ],
          ),
          if (overlapNote != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: c.warningContainer,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
                border: Border.all(color: c.warning),
              ),
              child: Text(
                overlapNote!,
                style: CadenceTypography.monoSm.copyWith(
                  color: c.onWarningContainer,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          if (onMergeAttempt != null)
            CadenceButton(
              label: 'Merge attempt',
              icon: Icons.call_merge,
              onPressed: onMergeAttempt,
            ),
          if (onLoadLatest != null) ...[
            const SizedBox(height: 8),
            CadenceButton(
              label: 'Load latest & re-apply',
              icon: Icons.refresh,
              variant: CadenceButtonVariant.secondary,
              onPressed: onLoadLatest,
            ),
          ],
          if (onOverwrite != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: onOverwrite,
              icon: Icon(Icons.warning_amber_rounded, size: 17, color: c.onErrorContainer),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(CadenceSpacing.touchTarget),
                side: BorderSide(color: c.error),
                foregroundColor: c.onErrorContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
                ),
              ),
              label: const Text('Overwrite with mine'),
            ),
          ],
          if (onCancel != null) ...[
            const SizedBox(height: 6),
            TextButton(
              onPressed: onCancel,
              child: Text(
                'Cancel',
                style: CadenceTypography.labelLg.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ),
          ],
          if (resultBanner != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: c.successContainer,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
                border: Border.all(color: c.success),
              ),
              child: Text(
                resultBanner!,
                style: CadenceTypography.bodySm.copyWith(
                  color: c.onSuccessContainer,
                ),
              ),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            'Every overwrite and merge creates a checkpoint — undo is always possible.',
            style: CadenceTypography.bodySm.copyWith(
              color: c.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}

class _ConflictVersionBlock extends StatelessWidget {
  const _ConflictVersionBlock({
    required this.label,
    required this.code,
    this.highlightAmber = false,
  });

  final String label;
  final String code;
  final bool highlightAmber;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      decoration: BoxDecoration(
        color: c.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
        border: Border.all(
          color: highlightAmber ? c.warning.withValues(alpha: 0.7) : c.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: c.surfaceContainerHigh,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(CadenceSpacing.radiusDefault - 1),
              ),
            ),
            child: Text(
              label,
              style: CadenceTypography.monoSm.copyWith(
                color: c.onSurface,
                fontSize: 10.5,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              code,
              style: CadenceTypography.monoSm.copyWith(
                color: c.onSurfaceVariant,
                fontSize: 11,
              ),
              maxLines: 8,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

// 3. Redaction mask style -----------------------------------------------------

class RedactionMaskChip extends StatelessWidget {
  const RedactionMaskChip({super.key, this.type = 'secret'});

  final String type;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Text(
        '██[REDACTED:$type]██',
        style: CadenceTypography.monoSm.copyWith(
          color: c.onErrorContainer,
          fontSize: 10.5,
        ),
      ),
    );
  }
}

// 4. Storage meter ------------------------------------------------------------

class StorageMeterBar extends StatelessWidget {
  const StorageMeterBar({
    super.key,
    required this.repoBytes,
    required this.checkpointsBytes,
    required this.indexBytes,
    required this.freeBytes,
    this.freeLabel,
  });

  final int repoBytes;
  final int checkpointsBytes;
  final int indexBytes;
  final int freeBytes;
  final String? freeLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final total = (repoBytes + checkpointsBytes + indexBytes + freeBytes).clamp(
      1,
      1 << 60,
    );
    int flexFor(int bytes) => bytes <= 0 ? 0 : ((bytes * 1000) / total).round().clamp(1, 1000);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
          child: Container(
            height: 10,
            color: c.surfaceContainerHighest,
            child: Row(
              children: [
                if (repoBytes > 0)
                  Expanded(
                    flex: flexFor(repoBytes),
                    child: Container(color: c.onWarningContainer),
                  ),
                if (checkpointsBytes > 0)
                  Expanded(
                    flex: flexFor(checkpointsBytes),
                    child: Container(color: c.modeGoal),
                  ),
                if (indexBytes > 0)
                  Expanded(
                    flex: flexFor(indexBytes),
                    child: Container(color: c.modeAsk),
                  ),
                if (freeBytes > 0)
                  Expanded(
                    flex: flexFor(freeBytes),
                    child: Container(color: c.surfaceContainerHigh),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 4,
          children: [
            _LegendDot(color: c.onWarningContainer, label: 'repo'),
            _LegendDot(color: c.modeGoal, label: 'checkpoints'),
            _LegendDot(color: c.modeAsk, label: 'index'),
            if (freeLabel != null)
              Text(
                freeLabel!,
                style: CadenceTypography.monoSm.copyWith(
                  color: c.onSurfaceVariant,
                  fontSize: 11,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: CadenceTypography.bodySm.copyWith(
            color: c.onSurfaceVariant,
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}

// 5. CI log block -------------------------------------------------------------

class CiLogBlock extends StatefulWidget {
  const CiLogBlock({
    super.key,
    required this.logText,
    this.header = 'failing log — last 200 lines · redacted',
    this.initiallyExpanded = false,
  });

  final String logText;
  final String header;
  final bool initiallyExpanded;

  @override
  State<CiLogBlock> createState() => _CiLogBlockState();
}

class _CiLogBlockState extends State<CiLogBlock> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      decoration: BoxDecoration(
        color: c.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Icon(Icons.terminal, size: 15, color: c.onErrorContainer),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.header,
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurfaceVariant,
                        fontSize: 11,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copy log',
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    padding: EdgeInsets.zero,
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: widget.logText));
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        const SnackBar(
                          content: Text('Redacted CI log copied'),
                          duration: Duration(seconds: 2),
                        ),
                      );
                    },
                    icon: Icon(
                      Icons.content_copy,
                      size: 14,
                      color: c.onSurfaceVariant,
                    ),
                  ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: c.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: SelectableText(
                widget.logText,
                style: CadenceTypography.monoSm.copyWith(
                  color: c.onSurface,
                  fontSize: 11,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// 6. Wizard progress-dots row with skip chip ----------------------------------

class WizardProgressDots extends StatelessWidget {
  const WizardProgressDots({
    super.key,
    required this.totalSteps,
    required this.currentStep,
    this.skipLabel = 'Skip, add later',
    this.onSkip,
  });

  final int totalSteps;
  final int currentStep;
  final String skipLabel;
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              for (var i = 0; i < totalSteps; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: AnimatedContainer(
                    duration: CadenceMotion.stateChange,
                    width: i == currentStep ? 20 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: i < currentStep
                          ? c.onSuccessContainer
                          : i == currentStep
                          ? c.primary
                          : c.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(
                        CadenceSpacing.radiusFull,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (onSkip != null)
          InkWell(
            onTap: onSkip,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: c.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
                border: Border.all(color: c.outlineVariant),
              ),
              child: Text(
                skipLabel,
                style: CadenceTypography.labelSm.copyWith(
                  color: c.onSurfaceVariant,
                  fontSize: 11,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// 7. Update modal overlay style -----------------------------------------------

class UpdateModalOverlay extends StatelessWidget {
  const UpdateModalOverlay({
    super.key,
    required this.version,
    required this.changelog,
    required this.taskChipLabel,
    required this.onUpdateNow,
    required this.onLater,
    required this.onSnooze,
  });

  final String version;
  final String changelog;
  final String taskChipLabel;
  final VoidCallback onUpdateNow;
  final VoidCallback onLater;
  final VoidCallback onSnooze;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Material(
      color: Colors.black.withValues(alpha: 0.72),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                border: Border.all(color: c.primary),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: c.primaryContainer,
                          borderRadius: BorderRadius.circular(
                            CadenceSpacing.radiusDefault,
                          ),
                          border: Border.all(color: c.primary),
                        ),
                        child: Icon(
                          Icons.system_update,
                          size: 19,
                          color: c.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Update ready — $version',
                          style: CadenceTypography.titleMd.copyWith(
                            color: c.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    changelog,
                    style: CadenceTypography.bodySm.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: c.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(
                        CadenceSpacing.radiusDefault,
                      ),
                      border: Border.all(color: c.modeGoal.withValues(alpha: 0.6)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CadenceStatusChip(
                          label: taskChipLabel,
                          tone: CadenceChipTone.goal,
                          showDot: true,
                          pulse: true,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'DoDroide will wait for the current step to finish, save a checkpoint, then update — nothing is lost.',
                          style: CadenceTypography.bodySm.copyWith(
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  CadenceButton(
                    label: 'Update now (safe)',
                    icon: Icons.verified_user_outlined,
                    onPressed: onUpdateNow,
                  ),
                  const SizedBox(height: 8),
                  CadenceButton(
                    label: 'Later',
                    variant: CadenceButtonVariant.secondary,
                    onPressed: onLater,
                  ),
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: onSnooze,
                    child: Text(
                      'Snooze 1 h',
                      style: CadenceTypography.labelLg.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Never updates mid-tool-call.',
                    textAlign: TextAlign.center,
                    style: CadenceTypography.monoSm.copyWith(
                      color: c.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// 8. Paused-network banner ----------------------------------------------------

class PausedNetworkBanner extends StatelessWidget {
  const PausedNetworkBanner({
    super.key,
    required this.title,
    required this.subtitle,
    this.onResumeNow,
    this.onWhyPaused,
  });

  final String title;
  final String subtitle;
  final VoidCallback? onResumeNow;
  final VoidCallback? onWhyPaused;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.warningContainer,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.warning),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.wifi_off, size: 18, color: c.onWarningContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: CadenceTypography.titleSm.copyWith(
                        color: c.onWarningContainer,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: CadenceTypography.bodySm.copyWith(
                        color: c.onWarningContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (onResumeNow != null || onWhyPaused != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (onResumeNow != null)
                  TextButton(
                    onPressed: onResumeNow,
                    style: TextButton.styleFrom(
                      foregroundColor: c.onWarningContainer,
                    ),
                    child: const Text('Resume now'),
                  ),
                if (onWhyPaused != null)
                  TextButton(
                    onPressed: onWhyPaused,
                    style: TextButton.styleFrom(
                      foregroundColor: c.onWarningContainer,
                    ),
                    child: const Text('Why paused?'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// 9. Log viewer row -----------------------------------------------------------

class LogViewerRow extends StatefulWidget {
  const LogViewerRow({
    super.key,
    required this.level,
    required this.area,
    required this.device,
    required this.summary,
    required this.detail,
    this.timestamp,
  });

  final String level; // error | warn | info
  final String area;
  final String device;
  final String summary;
  final String detail;
  final String? timestamp;

  @override
  State<LogViewerRow> createState() => _LogViewerRowState();
}

class _LogViewerRowState extends State<LogViewerRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final dotColor = switch (widget.level.toLowerCase()) {
      'error' => c.onErrorContainer,
      'warn' || 'warning' => c.onWarningContainer,
      _ => c.onModePlanContainer,
    };
    return Container(
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  CadenceStatusChip(
                    label: widget.area,
                    tone: CadenceChipTone.neutral,
                  ),
                  const SizedBox(width: 4),
                  CadenceStatusChip(
                    label: widget.device,
                    tone: CadenceChipTone.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.summary,
                      style: CadenceTypography.bodySm.copyWith(
                        color: c.onSurface,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: c.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Container(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: c.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
                  border: Border.all(color: c.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SelectableText(
                      widget.detail,
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurfaceVariant,
                        fontSize: 11,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        if (widget.timestamp != null)
                          Text(
                            widget.timestamp!,
                            style: CadenceTypography.monoSm.copyWith(
                              color: c.onSurfaceVariant,
                              fontSize: 10.5,
                            ),
                          ),
                        TextButton.icon(
                          onPressed: () => Clipboard.setData(
                            ClipboardData(text: widget.detail),
                          ),
                          icon: const Icon(Icons.content_copy, size: 14),
                          label: const Text('Copy'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// 10. Backup manifest row -----------------------------------------------------

class BackupManifestRow extends StatelessWidget {
  const BackupManifestRow({
    super.key,
    required this.groupName,
    required this.itemCountLabel,
    this.policyLabel,
    this.onTogglePolicy,
    this.dimmed = false,
  });

  final String groupName;
  final String itemCountLabel;
  final String? policyLabel;
  final VoidCallback? onTogglePolicy;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Opacity(
      opacity: dimmed ? 0.55 : 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(
              dimmed ? Icons.lock_outline : Icons.check_circle_outline,
              size: 16,
              color: dimmed ? c.onSurfaceVariant : c.onSuccessContainer,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                groupName,
                style: CadenceTypography.bodyMd.copyWith(color: c.onSurface),
              ),
            ),
            Text(
              itemCountLabel,
              style: CadenceTypography.monoSm.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
            if (policyLabel != null) ...[
              const SizedBox(width: 8),
              InkWell(
                onTap: onTogglePolicy,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
                child: CadenceStatusChip(
                  label: policyLabel!,
                  tone: policyLabel == 'Replace'
                      ? CadenceChipTone.warning
                      : policyLabel == 'Merge'
                      ? CadenceChipTone.primary
                      : CadenceChipTone.neutral,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// 11. Performance profile chip ------------------------------------------------

class PerformanceProfileChip extends StatelessWidget {
  const PerformanceProfileChip({
    super.key,
    required this.tier,
    this.ramLabel,
  });

  /// `HIGH` | `MID` | `LOW`
  final String tier;
  final String? ramLabel;

  @override
  Widget build(BuildContext context) {
    final upper = tier.toUpperCase();
    final tone = switch (upper) {
      'HIGH' => CadenceChipTone.success,
      'LOW' => CadenceChipTone.warning,
      _ => CadenceChipTone.primary,
    };
    final label = ramLabel != null ? '$upper · $ramLabel' : upper;
    return CadenceStatusChip(
      label: label,
      icon: Icons.memory,
      tone: tone,
    );
  }
}
