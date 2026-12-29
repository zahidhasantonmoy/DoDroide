import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/goal/diff_gate.dart';
import '../../engine/security/guard_service.dart';

/// Stitch Screen: **DoDroide — Mobile Diff Review** (`DiffGate` card, §B).
class DiffGateCard extends StatefulWidget {
  const DiffGateCard({
    super.key,
    required this.request,
    required this.onApply,
    required this.onEditInEditor,
    required this.onReject,
    this.batchIndex = 1,
    this.batchTotal = 1,
    this.onApplyAll,
  });

  final DiffGateRequest request;
  final VoidCallback onApply;
  final VoidCallback onEditInEditor;
  final ValueChanged<String?> onReject;
  final int batchIndex;
  final int batchTotal;
  final VoidCallback? onApplyAll;

  @override
  State<DiffGateCard> createState() => _DiffGateCardState();
}

class _DiffGateCardState extends State<DiffGateCard> {
  bool _whyExpanded = true;
  int _hunkIdx = 0;
  final _deleteCtrl = TextEditingController();

  @override
  void dispose() {
    _deleteCtrl.dispose();
    super.dispose();
  }

  List<String> get _hunkHeaders => widget.request.unifiedDiff
      .split('\n')
      .where((l) => l.startsWith('@@'))
      .toList();

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final req = widget.request;
    final hunks = _hunkHeaders;
    final lines = req.unifiedDiff.split('\n');
    final isDestructive = req.isDeletion || req.isTier2;
    final canApply =
        !isDestructive ||
        GuardService.isValidTypedConfirmation(_deleteCtrl.text);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(
          color: isDestructive ? c.error : c.outlineVariant,
        ),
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
                    ? 'Tier-2 · Delete'
                    : 'Tier-1 · risk ${req.riskScore}',
                icon: isDestructive ? Icons.delete_forever : Icons.shield,
                tone: isDestructive
                    ? CadenceChipTone.error
                    : CadenceChipTone.warning,
              ),
              if (widget.batchTotal > 1)
                CadenceStatusChip(
                  label: '${widget.batchIndex} of ${widget.batchTotal} files',
                  tone: CadenceChipTone.neutral,
                ),
            ],
          ),
          const SizedBox(height: 10),
          // File header + hunk navigation
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
              border: Border.all(color: c.outlineVariant),
            ),
            child: Row(
              children: [
                Icon(Icons.difference, size: 16, color: c.onPrimaryContainer),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${req.filePath} · +${req.addedLines} −${req.removedLines}',
                    style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (hunks.length > 1) ...[
                  Text(
                    '${_hunkIdx + 1}/${hunks.length}',
                    style: CadenceTypography.monoSm.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                  ),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: () => setState(() {
                      _hunkIdx = (_hunkIdx - 1 + hunks.length) % hunks.length;
                    }),
                    icon: const Icon(Icons.keyboard_arrow_up, size: 18),
                  ),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: () => setState(() {
                      _hunkIdx = (_hunkIdx + 1) % hunks.length;
                    }),
                    icon: const Icon(Icons.keyboard_arrow_down, size: 18),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          // Unified diff block
          Container(
            constraints: const BoxConstraints(maxHeight: 240),
            decoration: BoxDecoration(
              color: c.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
              border: Border.all(color: c.outlineVariant),
            ),
            child: SingleChildScrollView(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in lines)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        color: line.startsWith('+')
                            ? c.successContainer
                            : (line.startsWith('-')
                                  ? c.errorContainer
                                  : Colors.transparent),
                        child: Text(
                          line,
                          style: CadenceTypography.monoSm.copyWith(
                            color: line.startsWith('+')
                                ? c.onSuccessContainer
                                : (line.startsWith('-')
                                      ? c.onErrorContainer
                                      : (line.startsWith('@@')
                                            ? c.onModePlanContainer
                                            : c.onSurfaceVariant)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          // Collapsible "Why this change"
          InkWell(
            onTap: () => setState(() => _whyExpanded = !_whyExpanded),
            child: Row(
              children: [
                Icon(
                  Icons.psychology,
                  size: 16,
                  color: c.onModeGoalContainer,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Why this change',
                    style: CadenceTypography.labelSm.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                ),
                Icon(
                  _whyExpanded ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: c.onSurfaceVariant,
                ),
              ],
            ),
          ),
          if (_whyExpanded) ...[
            const SizedBox(height: 4),
            Text(
              req.whyNote,
              style: CadenceTypography.bodySm.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
          ],
          if (isDestructive) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _deleteCtrl,
              onChanged: (_) => setState(() {}),
              style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
              decoration: const InputDecoration(
                hintText: 'type DELETE to confirm',
                isDense: true,
              ),
            ),
          ],
          const SizedBox(height: 10),
          CadenceButton(
            label: 'Apply',
            onPressed: canApply ? widget.onApply : null,
          ),
          const SizedBox(height: 6),
          CadenceButton(
            label: 'Edit in editor',
            variant: CadenceButtonVariant.secondary,
            onPressed: widget.onEditInEditor,
          ),
          const SizedBox(height: 6),
          CadenceButton(
            label: 'Reject — try another way',
            variant: CadenceButtonVariant.secondary,
            onPressed: () => widget.onReject(null),
          ),
          if (widget.onApplyAll != null && widget.batchTotal > 1) ...[
            const SizedBox(height: 6),
            TextButton(
              onPressed: widget.onApplyAll,
              child: const Text('Apply all in this task'),
            ),
          ],
        ],
      ),
    );
  }
}
