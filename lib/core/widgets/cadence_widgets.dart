import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../errors/app_error.dart';
import '../i18n/app_localizations.dart';
import '../theme/cadence_theme.dart';
import '../theme/cadence_typography.dart';
import 'cadence_feedback.dart';

enum CadenceButtonVariant { primary, secondary, destructive }

class CadenceButton extends StatelessWidget {
  const CadenceButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.variant = CadenceButtonVariant.primary,
    this.isLoading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final CadenceButtonVariant variant;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final (bg, fg, border) = switch (variant) {
      CadenceButtonVariant.primary => (c.primary, c.onPrimary, c.primary),
      CadenceButtonVariant.secondary => (
        c.secondary,
        c.onSecondary,
        c.outlineVariant,
      ),
      CadenceButtonVariant.destructive => (c.error, c.onError, c.error),
    };

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: CadenceSpacing.touchTarget),
      child: OutlinedButton(
        onPressed: isLoading ? null : onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          side: BorderSide(color: border, width: 1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isLoading) ...[
              SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: fg,
                ),
              ),
              const SizedBox(width: 8),
            ] else if (icon != null) ...[
              Icon(icon, size: 18),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                label,
                style: CadenceTypography.labelLg.copyWith(color: fg),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum CadenceChipTone {
  neutral,
  primary,
  success,
  warning,
  error,
  plan,
  ask,
  build,
  goal,
}

class CadenceStatusChip extends StatelessWidget {
  const CadenceStatusChip({
    super.key,
    required this.label,
    this.icon,
    this.tone = CadenceChipTone.neutral,
    this.showDot = false,
    this.pulse = false,
  });

  final String label;
  final IconData? icon;
  final CadenceChipTone tone;
  final bool showDot;
  final bool pulse;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final (bg, fg, border, dot) = switch (tone) {
      CadenceChipTone.neutral => (
        c.surfaceContainerHigh,
        c.onSurfaceVariant,
        c.outlineVariant,
        c.onSurfaceVariant,
      ),
      CadenceChipTone.primary => (
        c.primaryContainer,
        c.onPrimaryContainer,
        c.primary,
        c.accent,
      ),
      CadenceChipTone.success => (
        c.successContainer,
        c.onSuccessContainer,
        c.outlineVariant,
        c.onSuccessContainer,
      ),
      CadenceChipTone.warning => (
        c.warningContainer,
        c.onWarningContainer,
        c.outlineVariant,
        c.onWarningContainer,
      ),
      CadenceChipTone.error => (
        c.errorContainer,
        c.onErrorContainer,
        c.outlineVariant,
        c.onErrorContainer,
      ),
      CadenceChipTone.plan => (
        c.modePlanContainer,
        c.onModePlanContainer,
        c.modePlan,
        c.modePlan,
      ),
      CadenceChipTone.ask => (
        c.modeAskContainer,
        c.onModeAskContainer,
        c.modeAsk,
        c.modeAsk,
      ),
      CadenceChipTone.build => (
        c.modeBuildContainer,
        c.onModeBuildContainer,
        c.modeBuild,
        c.modeBuild,
      ),
      CadenceChipTone.goal => (
        c.modeGoalContainer,
        c.onModeGoalContainer,
        c.modeGoal,
        c.modeGoal,
      ),
    };

    return AnimatedContainer(
      duration: CadenceMotion.stateChange,
      curve: CadenceMotion.standardCurve,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
        border: Border.all(color: border, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            if (pulse)
              CadencePulseDot(color: dot, size: 6.5, active: true)
            else
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
            const SizedBox(width: 5),
          ] else if (icon != null) ...[
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              style: CadenceTypography.labelSm.copyWith(
                color: fg,
                fontSize: 11.5,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Pill badge displaying a git branch name in Spline Sans Mono.
class GitBranchPill extends StatelessWidget {
  const GitBranchPill({super.key, required this.branch, this.onTap});

  final String branch;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
        border: Border.all(color: c.outlineVariant, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.fork_right,
            size: 13,
            color: c.onSurfaceVariant,
          ),
          const SizedBox(width: 3),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 96),
            child: Text(
              branch,
              style: CadenceTypography.monoSm.copyWith(
                color: c.onSurface,
                fontSize: 11.5,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
      child: content,
    );
  }
}

/// Standard bottom sheet container matching DoDroide Dark Design System specs:
/// `#1C2128` surface, `16px` top corners, `1px` outline border, centered drag handle.
class BottomSheetShell extends StatelessWidget {
  const BottomSheetShell({
    super.key,
    required this.title,
    required this.child,
    this.leading,
    this.onClose,
    this.maxHeightFactor = 0.85,
  });

  final String title;
  final Widget child;
  final Widget? leading;
  final VoidCallback? onClose;
  final double maxHeightFactor;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final maxHeight = MediaQuery.sizeOf(context).height * maxHeightFactor;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: 520),
      child: Container(
        decoration: BoxDecoration(
          color: c.surfaceContainer,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(CadenceSpacing.radiusLg),
          ),
          border: Border(
            top: BorderSide(color: c.outlineVariant, width: 1),
            left: BorderSide(color: c.outlineVariant, width: 1),
            right: BorderSide(color: c.outlineVariant, width: 1),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.outlineVariant,
                      borderRadius: BorderRadius.circular(
                        CadenceSpacing.radiusFull,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      if (leading != null) ...[
                        leading!,
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          title,
                          style: CadenceTypography.titleMd.copyWith(
                            color: c.onSurface,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed:
                            onClose ?? () => Navigator.of(context).pop(),
                        icon: Icon(
                          Icons.close,
                          size: 18,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Divider(color: c.outlineVariant, height: 1),
            Flexible(child: child),
          ],
        ),
      ),
    );
  }
}

/// Reusable empty/error/recovery state card matching DoDroide Dark Design System.
class CadenceStateCard extends StatelessWidget {
  const CadenceStateCard({
    super.key,
    required this.title,
    required this.description,
    this.badgeLabel,
    this.badgeTone = CadenceChipTone.neutral,
    this.icon,
    this.actions = const [],
  });

  final String title;
  final String description;
  final String? badgeLabel;
  final CadenceChipTone badgeTone;
  final IconData? icon;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final borderColor = switch (badgeTone) {
      CadenceChipTone.error => c.error,
      CadenceChipTone.warning => c.warning,
      _ => c.outlineVariant,
    };

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 20, color: c.accent),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  title,
                  style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                ),
              ),
              if (badgeLabel != null)
                CadenceStatusChip(label: badgeLabel!, tone: badgeTone),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            description,
            style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
          ],
        ],
      ),
    );
  }
}

/// Centralized Error Alert Banner surfaced at the top of the app shell.
class ErrorAlertBanner extends StatelessWidget {
  const ErrorAlertBanner({
    super.key,
    required this.error,
    required this.onDismiss,
  });

  final AppError error;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final isWarn =
        error.severity == ErrorSeverity.warning ||
        error.severity == ErrorSeverity.info;
    final bg = isWarn ? c.warningContainer : c.errorContainer;
    final fg = isWarn ? c.onWarningContainer : c.onErrorContainer;
    final border = isWarn ? c.warning : c.error;

    return Material(
      color: bg,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: border, width: 1)),
        ),
        child: Row(
          children: [
            Icon(
              isWarn
                  ? Icons.warning_amber_rounded
                  : Icons.error_outline_rounded,
              color: fg,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    error.title,
                    style: CadenceTypography.titleSm.copyWith(color: fg),
                  ),
                  Text(
                    error.message,
                    style: CadenceTypography.bodySm.copyWith(color: fg),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            for (final action in error.actions.take(2))
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: TextButton(
                  onPressed: action.onTap,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    foregroundColor: fg,
                  ),
                  child: Text(
                    action.label,
                    style: CadenceTypography.labelLg.copyWith(color: fg),
                  ),
                ),
              ),
            if (error.technicalDetails != null)
              IconButton(
                tooltip: l10n.t('errorAlertDetails'),
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                onPressed: () => _showDiagnostics(context, error),
                icon: Icon(Icons.info_outline, color: fg, size: 20),
              ),
            if (error.dismissible)
              IconButton(
                tooltip: l10n.t('errorAlertDismiss'),
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                onPressed: onDismiss,
                icon: Icon(Icons.close, color: fg, size: 20),
              ),
          ],
        ),
      ),
    );
  }

  void _showDiagnostics(BuildContext context, AppError error) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusLg),
          side: BorderSide(color: c.outlineVariant),
        ),
        title: Text(
          error.title,
          style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
        ),
        content: SingleChildScrollView(
          child: SelectableText(
            error.toDiagnosticText(),
            style: CadenceTypography.monoSm.copyWith(color: c.onSurfaceVariant),
          ),
        ),
        actions: [
          CadenceButton(
            label: l10n.t('copyDiagnostics'),
            variant: CadenceButtonVariant.secondary,
            icon: Icons.copy,
            onPressed: () {
              Clipboard.setData(ClipboardData(text: error.toDiagnosticText()));
              Navigator.of(ctx).pop();
            },
          ),
          CadenceButton(
            label: l10n.t('errorAlertDismiss'),
            onPressed: () => Navigator.of(ctx).pop(),
          ),
        ],
      ),
    );
  }
}
