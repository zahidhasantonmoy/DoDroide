import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../core/widgets/hardening_widgets.dart';
import '../../engine/storage/repo_storage_guard.dart';

/// Stitch Screen A: **Pre-Clone Storage Check** (Feature E).
Future<GitCloneMode?> showPreCloneStorageSheet(
  BuildContext context, {
  required String repoName,
  required PreCloneCheckResult check,
}) {
  return showModalBottomSheet<GitCloneMode>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final c = ctx.cadence;
      return Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: c.surfaceContainerLow,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
          border: Border.all(color: c.warning),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '$repoName is ${check.repoSizeLabel} — ${check.pctLabel} of your free space',
                style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 12),
              StorageMeterBar(
                repoBytes: check.repoSizeBytes,
                checkpointsBytes: 0,
                indexBytes: 0,
                freeBytes: check.freeSpaceBytes,
                freeLabel:
                    '${PreCloneCheckResult.formatBytes(check.freeSpaceBytes)} free',
              ),
              const SizedBox(height: 14),
              CadenceButton(
                label: 'Partial clone (recommended)',
                icon: Icons.filter_alt_outlined,
                onPressed: () => Navigator.of(ctx).pop(GitCloneMode.partial),
              ),
              const SizedBox(height: 8),
              CadenceButton(
                label: 'Shallow clone (fastest)',
                icon: Icons.bolt,
                variant: CadenceButtonVariant.secondary,
                onPressed: () => Navigator.of(ctx).pop(GitCloneMode.shallow),
              ),
              const SizedBox(height: 8),
              CadenceButton(
                label: 'Full clone anyway',
                variant: CadenceButtonVariant.secondary,
                onPressed: () => Navigator.of(ctx).pop(GitCloneMode.full),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(null),
                child: const Text('Cancel'),
              ),
              Text(
                'Shallow: latest code only. Deepen later from Git hub.',
                textAlign: TextAlign.center,
                style: CadenceTypography.bodySm.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
