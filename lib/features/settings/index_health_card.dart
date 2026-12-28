import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/index/codebase_chunker.dart';

/// `Settings → Index` health card showing coverage, pending queue, and Rebuild (§12).
class IndexHealthCard extends StatelessWidget {
  const IndexHealthCard({
    super.key,
    required this.stats,
    this.pendingQueueCount = 0,
    this.onRebuild,
  });

  final CodebaseIndexStats stats;
  final int pendingQueueCount;
  final VoidCallback? onRebuild;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final kb = (stats.storageBytes / 1024).toStringAsFixed(1);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Codebase Index',
                  style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                ),
              ),
              CadenceStatusChip(
                label: stats.mode,
                tone: CadenceChipTone.success,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              CadenceStatusChip(
                label: '${stats.filesIndexed} files',
                tone: CadenceChipTone.neutral,
              ),
              CadenceStatusChip(
                label: '${stats.chunkCount} chunks',
                tone: CadenceChipTone.neutral,
              ),
              CadenceStatusChip(
                label: '$kb KB',
                tone: CadenceChipTone.neutral,
              ),
              CadenceStatusChip(
                label: 'pending: $pendingQueueCount',
                tone: pendingQueueCount > 0
                    ? CadenceChipTone.warning
                    : CadenceChipTone.neutral,
              ),
            ],
          ),
          if (onRebuild != null) ...[
            const SizedBox(height: 10),
            CadenceButton(
              label: 'Rebuild index',
              icon: Icons.refresh,
              variant: CadenceButtonVariant.secondary,
              onPressed: onRebuild,
            ),
          ],
        ],
      ),
    );
  }
}
