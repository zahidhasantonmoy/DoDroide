import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import 'storage_models.dart';
import 'storage_repository.dart';

class StorageStatusScreen extends ConsumerWidget {
  const StorageStatusScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final storageAsync = ref.watch(storageControllerProvider);

    return storageAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: CadenceStateCard(
          title: 'Storage error',
          description: err.toString(),
          badgeLabel: 'Error',
          badgeTone: CadenceChipTone.error,
          icon: Icons.folder_off_outlined,
        ),
      ),
      data: (storage) {
        final isFast = storage.mode == StorageMode.fastMode;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Back',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: () {
                    if (context.canPop()) {
                      context.pop();
                    } else {
                      final isTablet = MediaQuery.sizeOf(context).width >= 600;
                      context.go(isTablet ? '/projects' : '/more');
                    }
                  },
                  icon: Icon(Icons.arrow_back, color: c.onSurface),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    l10n.t('storageTitle'),
                    style: CadenceTypography.headlineMd.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: c.surfaceContainer,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                border: Border.all(
                  color: storage.isLowDisk ? c.warning : c.outlineVariant,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      CadenceStatusChip(
                        label: isFast
                            ? 'Fast Mode (Path C)'
                            : 'SAF Mode (Path B)',
                        tone: isFast
                            ? CadenceChipTone.warning
                            : CadenceChipTone.primary,
                      ),
                      if (storage.lastWriteTestOk == true)
                        const CadenceStatusChip(
                          label: 'Writable',
                          icon: Icons.check_circle_outline,
                          tone: CadenceChipTone.success,
                        ),
                      if (storage.lastWriteTestOk == false)
                        const CadenceStatusChip(
                          label: 'Write failed',
                          icon: Icons.error_outline,
                          tone: CadenceChipTone.error,
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    storage.activeDisplayPath,
                    style: CadenceTypography.monoMd.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${l10n.t('freeSpace')}: ${storage.freeSpaceLabel}',
                    style: CadenceTypography.bodySm.copyWith(
                      color: storage.isLowDisk ? c.warning : c.onSurfaceVariant,
                    ),
                  ),
                  if (storage.lastSyncAt != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Last sync: ${storage.lastSyncAt!.toLocal()}',
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (storage.migrationProgress != null) ...[
                    const SizedBox(height: 12),
                    LinearProgressIndicator(
                      value: storage.migrationProgress!.fraction,
                      backgroundColor: c.surfaceContainerHighest,
                      color: c.primary,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${storage.migrationProgress!.copiedFiles + storage.migrationProgress!.skippedFiles}/${storage.migrationProgress!.totalFiles} · ${storage.migrationProgress!.currentFile}',
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                CadenceButton(
                  label: l10n.t('grantSafFolder'),
                  icon: Icons.folder_open,
                  onPressed: storage.isBusy
                      ? null
                      : () => ref
                            .read(storageControllerProvider.notifier)
                            .grantSafRoot(),
                ),
                CadenceButton(
                  label: l10n.t('syncNow'),
                  icon: Icons.sync,
                  variant: CadenceButtonVariant.secondary,
                  onPressed: storage.isBusy
                      ? null
                      : () => ref
                            .read(storageControllerProvider.notifier)
                            .syncFastModeToSaf(),
                ),
                CadenceButton(
                  label: l10n.t('runWriteTest'),
                  icon: Icons.fact_check_outlined,
                  variant: CadenceButtonVariant.secondary,
                  onPressed: storage.isBusy
                      ? null
                      : () => ref
                            .read(storageControllerProvider.notifier)
                            .runWriteTest(),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                border: Border.all(color: c.outlineVariant),
              ),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  l10n.t('fastModeToggle'),
                  style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                ),
                subtitle: Text(
                  l10n.t('fastModeWarning'),
                  style: CadenceTypography.bodySm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
                value: isFast,
                onChanged: storage.isBusy
                    ? null
                    : (val) {
                        if (val) {
                          _confirmFastMode(context, ref);
                        } else {
                          ref
                              .read(storageControllerProvider.notifier)
                              .setFastMode(false);
                        }
                      },
              ),
            ),
          ],
        );
      },
    );
  }

  void _confirmFastMode(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final storageNotifier = ref.read(storageControllerProvider.notifier);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusLg),
          side: BorderSide(color: c.warning),
        ),
        title: Text(
          l10n.t('fastModeToggle'),
          style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
        ),
        content: Text(
          l10n.t('fastModeWarning'),
          style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
        ),
        actions: [
          CadenceButton(
            label: l10n.t('cancel'),
            variant: CadenceButtonVariant.secondary,
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          CadenceButton(
            label: l10n.t('enable'),
            onPressed: () {
              Navigator.of(ctx).pop();
              storageNotifier.setFastMode(true);
            },
          ),
        ],
      ),
    );
  }
}
