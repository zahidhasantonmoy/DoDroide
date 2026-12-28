import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/power/skills_manager.dart';

/// Stitch Screen: **Skills Manager** (§11).
class SkillsManagerScreen extends StatelessWidget {
  const SkillsManagerScreen({
    super.key,
    required this.skills,
    this.onCreate,
    this.onDelete,
  });

  final List<SkillDefinition> skills;
  final VoidCallback? onCreate;
  final ValueChanged<String>? onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Skills Manager',
                style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
              ),
            ),
            if (onCreate != null)
              CadenceButton(
                label: 'New skill',
                icon: Icons.add,
                onPressed: onCreate,
              ),
          ],
        ),
        const SizedBox(height: 12),
        for (final s in skills)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                border: Border.all(color: c.outlineVariant),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              s.slashCommand,
                              style: CadenceTypography.monoMd.copyWith(
                                color: c.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            CadenceStatusChip(
                              label: s.isBuiltIn ? 'built-in' : 'custom',
                              tone: s.isBuiltIn
                                  ? CadenceChipTone.plan
                                  : CadenceChipTone.goal,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          s.description,
                          style: CadenceTypography.bodySm.copyWith(
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!s.isBuiltIn && onDelete != null)
                    IconButton(
                      onPressed: () => onDelete!(s.name),
                      icon: Icon(Icons.delete_outline, color: c.error),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
