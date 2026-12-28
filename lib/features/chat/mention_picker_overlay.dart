import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/chat/mention_resolver.dart';

/// Stitch Screen: **Mobile Chat (@-Mention Picker)** overlay (§9).
class MentionPickerOverlay extends StatelessWidget {
  const MentionPickerOverlay({
    super.key,
    required this.items,
    required this.onSelect,
  });

  final List<MentionItem> items;
  final ValueChanged<MentionItem> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      constraints: const BoxConstraints(maxHeight: 260),
      decoration: BoxDecoration(
        color: c.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.outlineVariant),
      ),
      child: ListView.builder(
        shrinkWrap: true,
        itemCount: items.length,
        itemBuilder: (context, i) {
          final item = items[i];
          return ListTile(
            dense: true,
            title: Text(
              item.label,
              style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: item.detail.isEmpty
                ? null
                : Text(
                    item.detail,
                    style: CadenceTypography.bodySm.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
            trailing: CadenceStatusChip(
              label: item.kind.name,
              tone: CadenceChipTone.neutral,
            ),
            onTap: () => onSelect(item),
          );
        },
      ),
    );
  }
}
