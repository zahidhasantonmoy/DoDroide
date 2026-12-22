import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../errors/app_error.dart';
import '../i18n/app_localizations.dart';
import '../theme/cadence_theme.dart';
import '../theme/cadence_typography.dart';

enum CadenceButtonVariant { primary, secondary, destructive }

class CadenceButton extends StatelessWidget {
  const CadenceButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.variant = CadenceButtonVariant.primary,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final CadenceButtonVariant variant;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final (bg, fg, border) = switch (variant) {
      CadenceButtonVariant.primary => (c.primary, c.onPrimary, c.primary),
      CadenceButtonVariant.secondary => (
        c.surfaceContainer,
        c.onSurface,
        c.outlineVariant,
      ),
      CadenceButtonVariant.destructive => (c.error, c.onError, c.error),
    };

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: CadenceSpacing.touchTarget),
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          side: BorderSide(color: border, width: 1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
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

enum CadenceChipTone { neutral, primary, success, warning, error }

class CadenceStatusChip extends StatelessWidget {
  const CadenceStatusChip({
    super.key,
    required this.label,
    this.icon,
    this.tone = CadenceChipTone.neutral,
  });

  final String label;
  final IconData? icon;
  final CadenceChipTone tone;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final (bg, fg, border) = switch (tone) {
      CadenceChipTone.neutral => (
        c.surfaceContainerHigh,
        c.onSurfaceVariant,
        c.outlineVariant,
      ),
      CadenceChipTone.primary => (
        c.primaryContainer,
        c.onPrimaryContainer,
        c.primary,
      ),
      CadenceChipTone.success => (
        c.successContainer,
        c.onSuccessContainer,
        c.success,
      ),
      CadenceChipTone.warning => (
        c.warningContainer,
        c.onWarningContainer,
        c.warning,
      ),
      CadenceChipTone.error => (c.errorContainer, c.onErrorContainer, c.error),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusXs),
        border: Border.all(color: border, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 4),
          ],
          Text(label, style: CadenceTypography.labelSm.copyWith(color: fg)),
        ],
      ),
    );
  }
}

/// Reusable empty/error/recovery state card matching Stitch States Board.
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
        color: c.surfaceContainer,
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
                Icon(icon, size: 20, color: c.primary),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  title,
                  style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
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
                    style: CadenceTypography.titleMd.copyWith(color: fg),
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
                    minimumSize: const Size(48, 48),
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
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => _showDiagnostics(context, error),
                icon: Icon(Icons.info_outline, color: fg, size: 20),
              ),
            if (error.dismissible)
              IconButton(
                tooltip: l10n.t('errorAlertDismiss'),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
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
          style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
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
