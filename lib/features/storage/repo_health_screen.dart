import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../core/widgets/hardening_widgets.dart';
import '../../engine/storage/repo_storage_guard.dart';

/// Stitch Screen B: **Repo health** (Feature E).
class RepoHealthScreen extends StatelessWidget {
  const RepoHealthScreen({
    super.key,
    required this.report,
    this.onPruneCheckpoints,
    this.onGitGc,
    this.onRebuildIndex,
  });

  final RepoHealthReport report;
  final VoidCallback? onPruneCheckpoints;
  final VoidCallback? onGitGc;
  final VoidCallback? onRebuildIndex;

  String _mb(int bytes) =>
      bytes >= 1024 * 1024 * 1024
          ? '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB'
          : '${(bytes / (1024 * 1024)).round()} MB';

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final maxDir = report.topDirectories.isEmpty
        ? 1
        : report.topDirectories.first.bytes.clamp(1, 1 << 60);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Repo health',
          style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
        ),
        const SizedBox(height: 12),
        if (report.isLowStorage) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.errorContainer,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
              border: Border.all(color: c.error),
            ),
            child: Text(
              '${_mb(report.freeBytes)} left — goal paused (paused: storage) · Cleanup now',
              style: CadenceTypography.bodySm.copyWith(
                color: c.onErrorContainer,
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (report.isOnSafSdCard) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.warningContainer,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
              border: Border.all(color: c.warning),
            ),
            child: Text(
              'Projects on SD card are slow for git — consider app storage.',
              style: CadenceTypography.bodySm.copyWith(
                color: c.onWarningContainer,
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: StorageMeterBar(
            repoBytes: report.repoBytes,
            checkpointsBytes: report.checkpointsBytes,
            indexBytes: report.indexBytes,
            freeBytes: report.freeBytes,
            freeLabel: '${_mb(report.freeBytes)} free',
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Top directories',
                style: CadenceTypography.titleSm.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 8),
              for (final d in report.topDirectories) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      d.name,
                      style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
                    ),
                    Text(
                      _mb(d.bytes),
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: (d.bytes / maxDir).clamp(0.02, 1.0),
                  backgroundColor: c.surfaceContainerHighest,
                  color: c.primary,
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            CadenceButton(
              label: 'Prune old checkpoints',
              variant: CadenceButtonVariant.secondary,
              onPressed: onPruneCheckpoints,
            ),
            CadenceButton(
              label: 'git gc',
              variant: CadenceButtonVariant.secondary,
              onPressed: onGitGc,
            ),
            CadenceButton(
              label: 'Rebuild index',
              variant: CadenceButtonVariant.secondary,
              onPressed: onRebuildIndex,
            ),
          ],
        ),
      ],
    );
  }
}
