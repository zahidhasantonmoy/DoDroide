import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/security/guard_service.dart';

/// Unified **GuardService** confirmation card rendered identically on phone
/// chat and Web Remote (§F).
///
/// - **Dangerous (amber):** Approve / Deny + optional `"Always allow exact command"`.
/// - **Destructive (red):** NEVER allowlistable; requires exact typed `DELETE`.
class GuardConfirmationCard extends StatefulWidget {
  const GuardConfirmationCard({
    super.key,
    required this.evaluation,
    required this.onApprove,
    required this.onDeny,
    this.onAlwaysAllowExact,
  });

  final GuardEvaluation evaluation;
  final VoidCallback onApprove;
  final VoidCallback onDeny;
  final VoidCallback? onAlwaysAllowExact;

  @override
  State<GuardConfirmationCard> createState() => _GuardConfirmationCardState();
}

class _GuardConfirmationCardState extends State<GuardConfirmationCard> {
  final _confirmCtrl = TextEditingController();

  @override
  void dispose() {
    _confirmCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final ev = widget.evaluation;
    final isDestructive = ev.level == GuardLevel.destructive;
    final accent = isDestructive ? c.error : c.warning;
    final containerBg = isDestructive ? c.errorContainer : c.warningContainer;
    final onContainer = isDestructive
        ? c.onErrorContainer
        : c.onWarningContainer;
    final canApprove =
        !isDestructive ||
        GuardService.isValidTypedConfirmation(_confirmCtrl.text);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: accent),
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
                label: isDestructive
                    ? 'Destructive · Hard stop'
                    : 'Dangerous · Review',
                icon: isDestructive ? Icons.gpp_bad_outlined : Icons.warning_amber,
                tone: isDestructive
                    ? CadenceChipTone.error
                    : CadenceChipTone.warning,
              ),
              CadenceStatusChip(
                label: 'Risk ${ev.riskScore}',
                tone: isDestructive
                    ? CadenceChipTone.error
                    : CadenceChipTone.warning,
              ),
            ],
          ),
          if (ev.voiceTranscript != null &&
              ev.voiceTranscript!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: containerBg,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
              ),
              child: Text(
                'Voice transcript: "${ev.voiceTranscript}"',
                style: CadenceTypography.bodySm.copyWith(color: onContainer),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: c.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
              border: Border.all(color: c.outlineVariant),
            ),
            child: SelectableText(
              ev.command,
              style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            ev.reason,
            style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
          ),
          if (isDestructive) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _confirmCtrl,
              onChanged: (_) => setState(() {}),
              style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
              decoration: InputDecoration(
                hintText: 'type DELETE to confirm',
                isDense: true,
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: c.outlineVariant),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: c.error),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              CadenceButton(
                label: 'Approve',
                onPressed: canApprove ? widget.onApprove : null,
              ),
              CadenceButton(
                label: 'Deny',
                variant: CadenceButtonVariant.secondary,
                onPressed: widget.onDeny,
              ),
              if (!isDestructive && widget.onAlwaysAllowExact != null)
                CadenceButton(
                  label: 'Always allow this exact command',
                  variant: CadenceButtonVariant.secondary,
                  onPressed: widget.onAlwaysAllowExact,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
