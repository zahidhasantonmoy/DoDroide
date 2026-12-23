import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../ide/ide_controller.dart';
import '../storage/storage_models.dart';
import '../storage/storage_repository.dart';
import 'new_project_sheet.dart';
import 'project_models.dart';
import 'projects_controller.dart';

final safeModeVisibleProvider = StateProvider<bool>((ref) => false);

class ProjectsHomeScreen extends ConsumerWidget {
  const ProjectsHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final isTablet = MediaQuery.sizeOf(context).width >= 600;
    final safeMode = ref.watch(safeModeVisibleProvider);
    final storageAsync = ref.watch(storageControllerProvider);
    final projectsAsync = ref.watch(projectsControllerProvider);

    return projectsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: CadenceStateCard(
          title: 'Storage error',
          description: err.toString(),
          badgeLabel: 'Error',
          badgeTone: CadenceChipTone.error,
          icon: Icons.folder_off_outlined,
          actions: [
            CadenceButton(
              label: l10n.t('errorAlertRetry'),
              icon: Icons.refresh,
              onPressed: () => ref.invalidate(projectsControllerProvider),
            ),
          ],
        ),
      ),
      data: (state) {
        final filtered = state.filteredProjects;
        final storage = storageAsync.valueOrNull;

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Flexible(
                      child: Text(
                        l10n.t('projectsTitle'),
                        style: CadenceTypography.headlineLg.copyWith(
                          color: c.onSurface,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${state.projects.length}',
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    CadenceButton(
                      label: l10n.t('newProject'),
                      icon: Icons.add,
                      onPressed: () => NewProjectBottomSheet.show(context),
                    ),
                    CadenceButton(
                      label: l10n.t('openFolder'),
                      icon: Icons.folder_open,
                      variant: CadenceButtonVariant.secondary,
                      onPressed: () => ref
                          .read(projectsControllerProvider.notifier)
                          .attachExternalProject(),
                    ),
                    if (isTablet)
                      CadenceButton(
                        label: l10n.t('cloneGit'),
                        icon: Icons.account_tree_outlined,
                        variant: CadenceButtonVariant.secondary,
                        onPressed: () => NewProjectBottomSheet.show(
                          context,
                          initialSource: ProjectSourceType.github,
                        ),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (storage != null) _StorageBar(storage: storage),
            const SizedBox(height: 12),
            TextField(
              onChanged: (v) => ref
                  .read(projectsControllerProvider.notifier)
                  .setSearchQuery(v),
              decoration: InputDecoration(
                hintText: l10n.t('searchProjectsHint'),
                prefixIcon: const Icon(Icons.search, size: 18),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _FilterButton(
                  label: l10n.t('filterAll'),
                  selected: state.filter == 'all',
                  onTap: () => ref
                      .read(projectsControllerProvider.notifier)
                      .setFilter('all'),
                ),
                _FilterButton(
                  label: l10n.t('filterRecent'),
                  selected: state.filter == 'recent',
                  onTap: () => ref
                      .read(projectsControllerProvider.notifier)
                      .setFilter('recent'),
                ),
                _FilterButton(
                  label: l10n.t('filterExternal'),
                  selected: state.filter == 'external',
                  onTap: () => ref
                      .read(projectsControllerProvider.notifier)
                      .setFilter('external'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (safeMode) ...[
              CadenceStateCard(
                title: l10n.t('safeModeTitle'),
                description: l10n.t('safeModeBody'),
                badgeLabel: 'Safe mode',
                badgeTone: CadenceChipTone.warning,
                icon: Icons.health_and_safety_outlined,
                actions: [
                  CadenceButton(
                    label: l10n.t('safeModeRestore'),
                    icon: Icons.restore,
                    onPressed: () async {
                      final safeNotifier = ref.read(
                        safeModeVisibleProvider.notifier,
                      );
                      final restored = await ref
                          .read(ideControllerProvider.notifier)
                          .restoreUnsavedDrafts();
                      safeNotifier.state = false;
                      if (restored > 0 && context.mounted) {
                        context.go('/workspace');
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],
            if (filtered.isEmpty)
              CadenceStateCard(
                title: l10n.t('noProjectsTitle'),
                description: l10n.t('noProjectsBody'),
                icon: Icons.folder_open,
                actions: [
                  CadenceButton(
                    label: l10n.t('newProject'),
                    icon: Icons.add,
                    onPressed: () => NewProjectBottomSheet.show(context),
                  ),
                  CadenceButton(
                    label: l10n.t('openFolder'),
                    icon: Icons.folder_open,
                    variant: CadenceButtonVariant.secondary,
                    onPressed: () => ref
                        .read(projectsControllerProvider.notifier)
                        .attachExternalProject(),
                  ),
                ],
              )
            else if (isTablet)
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: filtered.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  mainAxisExtent: 156,
                ),
                itemBuilder: (context, index) => _ProjectCard(
                  project: filtered[index],
                  isActive: filtered[index].id == state.activeProjectId,
                ),
              )
            else
              Column(
                children: [
                  for (final proj in filtered)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _ProjectCard(
                        project: proj,
                        isActive: proj.id == state.activeProjectId,
                      ),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _StorageBar extends StatelessWidget {
  const _StorageBar({required this.storage});

  final StorageSettingsState storage;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final isSaf = storage.mode == StorageMode.saf;

    return Material(
      color: c.surfaceContainerLow,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
      child: InkWell(
        onTap: () => context.go('/storage'),
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
        child: Container(
          constraints: const BoxConstraints(
            minHeight: CadenceSpacing.touchTarget,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
            border: Border.all(
              color: storage.isLowDisk ? c.warning : c.outlineVariant,
            ),
          ),
          child: Row(
            children: [
              Icon(Icons.storage_outlined, size: 18, color: c.primary),
              const SizedBox(width: 8),
              CadenceStatusChip(
                label: isSaf ? 'SAF' : 'Fast Mode',
                tone: isSaf ? CadenceChipTone.primary : CadenceChipTone.warning,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  storage.activeDisplayPath,
                  style: CadenceTypography.monoSm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  storage.freeSpaceLabel,
                  style: CadenceTypography.monoSm.copyWith(
                    color: storage.isLowDisk ? c.warning : c.onSurfaceVariant,
                  ),
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 18, color: c.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProjectCard extends ConsumerWidget {
  const _ProjectCard({required this.project, required this.isActive});

  final ProjectRecord project;
  final bool isActive;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);

    return Material(
      color: c.surfaceContainer,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
      child: InkWell(
        onTap: () {
          ref
              .read(projectsControllerProvider.notifier)
              .setActiveProject(project.id);
          context.go('/workspace');
        },
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(
              color: isActive ? c.primary : c.outlineVariant,
              width: 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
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
                              project.name,
                              style: CadenceTypography.titleLg.copyWith(
                                color: c.onSurface,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (project.isExternal)
                              CadenceStatusChip(
                                label: l10n.t('filterExternal'),
                                icon: Icons.folder_special_outlined,
                                tone: CadenceChipTone.neutral,
                              ),
                            if (isActive)
                              const CadenceStatusChip(
                                label: 'Active',
                                tone: CadenceChipTone.primary,
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          project.path,
                          style: CadenceTypography.monoSm.copyWith(
                            color: c.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    icon: Icon(
                      Icons.more_vert,
                      color: c.onSurfaceVariant,
                      size: 20,
                    ),
                    color: c.surfaceContainerHigh,
                    onSelected: (value) async {
                      if (value == 'remove') {
                        await ref
                            .read(projectsControllerProvider.notifier)
                            .removeFromList(project.id);
                      } else if (value == 'delete') {
                        _confirmDelete(context, ref, project);
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'remove',
                        child: Text(l10n.t('removeFromList')),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(
                          l10n.t('deleteProjectFiles'),
                          style: TextStyle(color: c.error),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Divider(),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.account_tree_outlined, size: 15, color: c.primary),
                  const SizedBox(width: 6),
                  Text(
                    project.branch,
                    style: CadenceTypography.monoSm.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _relativeTime(project.lastOpenedAt),
                    style: CadenceTypography.monoSm.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _relativeTime(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  void _confirmDelete(BuildContext context, WidgetRef ref, ProjectRecord proj) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final projectsNotifier = ref.read(projectsControllerProvider.notifier);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusLg),
          side: BorderSide(color: c.error),
        ),
        title: Text(
          'Delete "${proj.name}"?',
          style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
        ),
        content: Text(
          proj.isExternal
              ? 'This removes the external project from DoDroide only. Your folder on disk will stay untouched.'
              : 'Choose whether to remove from the list only or permanently delete the project folder and files.',
          style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
        ),
        actions: [
          CadenceButton(
            label: l10n.t('cancel'),
            variant: CadenceButtonVariant.secondary,
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          CadenceButton(
            label: l10n.t('removeFromList'),
            variant: CadenceButtonVariant.secondary,
            onPressed: () async {
              Navigator.of(ctx).pop();
              await projectsNotifier.removeFromList(proj.id);
            },
          ),
          if (!proj.isExternal)
            CadenceButton(
              label: l10n.t('deleteProjectFiles'),
              variant: CadenceButtonVariant.destructive,
              onPressed: () async {
                Navigator.of(ctx).pop();
                await projectsNotifier.deleteProjectWithFiles(proj.id);
              },
            ),
        ],
      ),
    );
  }
}

class _FilterButton extends StatelessWidget {
  const _FilterButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: CadenceSpacing.touchTarget),
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          elevation: 0,
          backgroundColor: selected ? c.primaryContainer : c.surfaceContainer,
          foregroundColor: selected ? c.onPrimaryContainer : c.onSurface,
          side: BorderSide(color: selected ? c.primary : c.outlineVariant),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
          ),
        ),
        child: Text(label, style: CadenceTypography.labelLg),
      ),
    );
  }
}
