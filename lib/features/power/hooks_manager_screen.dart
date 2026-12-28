import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/power/hooks_engine.dart';

/// Stitch Screen: **Hooks Manager** (§10).
class HooksManagerScreen extends StatelessWidget {
  const HooksManagerScreen({
    super.key,
    required this.hooks,
    this.onToggle,
    this.onTestRun,
  });

  final List<HookConfig> hooks;
  final void Function(String id, bool enabled)? onToggle;
  final ValueChanged<HookConfig>? onTestRun;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Hooks Manager',
          style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
        ),
        const SizedBox(height: 6),
        Text(
          'Disabled by default. Shell hooks are vetted by GuardService.',
          style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        for (final h in hooks)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                border: Border.all(
                  color: h.enabled ? c.primary : c.outlineVariant,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          h.name,
                          style: CadenceTypography.titleSm.copyWith(
                            color: c.onSurface,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Switch(
                        value: h.enabled,
                        onChanged: onToggle != null
                            ? (v) => onToggle!(h.id, v)
                            : null,
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      CadenceStatusChip(
                        label: h.event.wireName,
                        tone: CadenceChipTone.neutral,
                      ),
                      CadenceStatusChip(
                        label: h.kind.name,
                        tone: CadenceChipTone.plan,
                      ),
                      if (h.canBlock)
                        const CadenceStatusChip(
                          label: 'can block',
                          tone: CadenceChipTone.warning,
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    h.target,
                    style: CadenceTypography.monoSm.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                  ),
                  if (onTestRun != null) ...[
                    const SizedBox(height: 8),
                    CadenceButton(
                      label: 'Test run',
                      variant: CadenceButtonVariant.secondary,
                      onPressed: () => onTestRun!(h),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}
