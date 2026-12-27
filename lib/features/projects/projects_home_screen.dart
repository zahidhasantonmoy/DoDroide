import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/goal/goal_models.dart';
import '../goal/goal_controller.dart';
import '../goal/goal_widgets.dart';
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

        return Stack(
          children: [
            Column(
              children: [
                // Segmented Filter Row: All / Recent / External
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: c.surfaceContainerLow,
                    border: Border(
                      bottom: BorderSide(color: c.outlineVariant, width: 1),
                    ),
                  ),
                  child: _SegmentedFilterBar(
                    selected: state.filter,
                    allLabel: l10n.t('filterAll'),
                    recentLabel: l10n.t('filterRecent'),
                    externalLabel: l10n.t('filterExternal'),
                    onChanged: (f) => ref
                        .read(projectsControllerProvider.notifier)
                        .setFilter(f),
                  ),
                ),

                // Main Scrollable Content
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      12,
                      16,
                      isTablet ? 24 : 88,
                    ),
                    children: [
                      // Search & Quick Action Header
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              onChanged: (v) => ref
                                  .read(projectsControllerProvider.notifier)
                                  .setSearchQuery(v),
                              decoration: InputDecoration(
                                hintText: l10n.t('searchProjectsHint'),
                                isDense: true,
                                prefixIcon: Icon(
                                  Icons.search,
                                  size: 18,
                                  color: c.onSurfaceVariant,
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: () => ref
                                .read(projectsControllerProvider.notifier)
                                .attachExternalProject(),
                            icon: const Icon(Icons.folder_open, size: 16),
                            label: Text(
                              l10n.t('openFolder'),
                              style: CadenceTypography.labelSm,
                            ),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(44, 42),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              backgroundColor: c.secondary,
                              foregroundColor: c.onSecondary,
                              side: BorderSide(color: c.outlineVariant),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  CadenceSpacing.radiusDefault,
                                ),
                              ),
                            ),
                          ),
                          if (isTablet) ...[
                            const SizedBox(width: 8),
                            CadenceButton(
                              label: l10n.t('newProject'),
                              icon: Icons.add,
                              onPressed: () =>
                                  NewProjectBottomSheet.show(context),
                            ),
                            const SizedBox(width: 8),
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
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Slim Extensions Summary Card (Stitch Design)
                      const _ExtensionsSummaryCard(),
                      const SizedBox(height: 10),

                      // Compact Storage Status Bar
                      if (storage != null) ...[
                        _StorageBar(storage: storage),
                        const SizedBox(height: 12),
                      ],

                      // Stitch Goals Section (Screen 6: Projects Home — Goals)
                      const _ProjectsGoalsSection(),
                      const SizedBox(height: 12),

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
                        const SizedBox(height: 12),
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
                              onPressed: () =>
                                  NewProjectBottomSheet.show(context),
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
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                mainAxisSpacing: 12,
                                crossAxisSpacing: 12,
                                mainAxisExtent: 158,
                              ),
                          itemBuilder: (context, index) => _ProjectCard(
                            project: filtered[index],
                            isActive:
                                filtered[index].id == state.activeProjectId,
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
                  ),
                ),
              ],
            ),

            // Large Pill "New project" FAB bottom-right on phone
            if (!isTablet)
              Positioned(
                right: 16,
                bottom: 16,
                child: Material(
                  color: c.primary,
                  borderRadius: BorderRadius.circular(
                    CadenceSpacing.radiusFull,
                  ),
                  child: InkWell(
                    onTap: () => NewProjectBottomSheet.show(context),
                    borderRadius: BorderRadius.circular(
                      CadenceSpacing.radiusFull,
                    ),
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(
                          CadenceSpacing.radiusFull,
                        ),
                        border: Border.all(color: c.accent, width: 1),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add, size: 20, color: c.onPrimary),
                          const SizedBox(width: 8),
                          Text(
                            l10n.t('newProject'),
                            style: CadenceTypography.labelLg.copyWith(
                              color: c.onPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SegmentedFilterBar extends StatelessWidget {
  const _SegmentedFilterBar({
    required this.selected,
    required this.allLabel,
    required this.recentLabel,
    required this.externalLabel,
    required this.onChanged,
  });

  final String selected;
  final String allLabel;
  final String recentLabel;
  final String externalLabel;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final items = [
      ('all', allLabel),
      ('recent', recentLabel),
      ('external', externalLabel),
    ];

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: c.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
        border: Border.all(color: c.outlineVariant, width: 1),
      ),
      child: Row(
        children: [
          for (final (key, label) in items)
            Expanded(
              child: InkWell(
                onTap: () => onChanged(key),
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
                child: AnimatedContainer(
                  duration: CadenceMotion.stateChange,
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected == key
                        ? c.primaryContainer
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(
                      CadenceSpacing.radiusSm,
                    ),
                  ),
                  child: Text(
                    label,
                    style: CadenceTypography.labelSm.copyWith(
                      color: selected == key
                          ? c.onPrimaryContainer
                          : c.onSurfaceVariant,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ExtensionsSummaryCard extends StatelessWidget {
  const _ExtensionsSummaryCard();

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.outlineVariant, width: 1),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Extensions',
                  style: CadenceTypography.labelSm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
                Text(
                  'Runtime',
                  style: CadenceTypography.monoSm.copyWith(
                    color: c.onSurfaceVariant,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          Divider(color: c.outlineVariant, height: 1),
          _ExtensionRow(
            dotColor: c.onSuccessContainer,
            label: 'AGENTS.md',
            status: 'Rules',
            statusColor: c.onSuccessContainer,
            isMono: true,
            onTap: () => context.go('/settings/extensions'),
          ),
          _ExtensionRow(
            dotColor: c.onSuccessContainer,
            label: 'MCP servers',
            status: 'Manage',
            statusColor: c.onSurfaceVariant,
            onTap: () => context.go('/settings/extensions'),
          ),
          _ExtensionRow(
            dotColor: c.accent,
            label: 'Skills & Config',
            status: 'Editor',
            statusColor: c.onSurfaceVariant,
            onTap: () => context.go('/settings/config-editor'),
          ),
        ],
      ),
    );
  }
}

class _ExtensionRow extends StatelessWidget {
  const _ExtensionRow({
    required this.dotColor,
    required this.label,
    required this.status,
    required this.statusColor,
    required this.onTap,
    this.isMono = false,
  });

  final Color dotColor;
  final String label;
  final String status;
  final Color statusColor;
  final VoidCallback onTap;
  final bool isMono;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style:
                    (isMono
                            ? CadenceTypography.monoSm
                            : CadenceTypography.bodySm)
                        .copyWith(color: c.onSurface),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              status,
              style: CadenceTypography.bodySm.copyWith(color: statusColor),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 16, color: c.onSurfaceVariant),
          ],
        ),
      ),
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
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
      child: InkWell(
        onTap: () => context.go('/storage'),
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
            border: Border.all(
              color: storage.isLowDisk ? c.warning : c.outlineVariant,
            ),
          ),
          child: Row(
            children: [
              Icon(Icons.storage_outlined, size: 16, color: c.accent),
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
                    fontSize: 11,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                storage.freeSpaceLabel,
                style: CadenceTypography.monoSm.copyWith(
                  color: storage.isLowDisk ? c.warning : c.onSurfaceVariant,
                  fontSize: 11,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.chevron_right, size: 16, color: c.onSurfaceVariant),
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
    final sparkColor = isActive
        ? c.onSuccessContainer
        : (project.isExternal ? c.accent : c.onSurfaceVariant);

    return Material(
      color: c.surfaceContainerLow,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
      child: InkWell(
        onTap: () {
          ref
              .read(projectsControllerProvider.notifier)
              .setActiveProject(project.id);
          context.go('/workspace');
        },
        onLongPress: () => _showContextSheet(context, ref, project),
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
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                project.name,
                                style: CadenceTypography.titleMd.copyWith(
                                  color: c.onSurface,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (project.isExternal) ...[
                              const SizedBox(width: 6),
                              Icon(
                                Icons.folder_special_outlined,
                                size: 15,
                                color: c.onSurfaceVariant,
                              ),
                            ],
                            if (isActive) ...[
                              const SizedBox(width: 6),
                              const CadenceStatusChip(
                                label: 'Active',
                                showDot: true,
                                tone: CadenceChipTone.success,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Text(
                              _relativeTime(project.lastOpenedAt),
                              style: CadenceTypography.bodySm.copyWith(
                                color: c.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 8),
                            GitBranchPill(branch: project.branch),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      SizedBox(
                        width: 64,
                        height: 28,
                        child: CustomPaint(
                          painter: _SparklinePainter(
                            color: sparkColor,
                            seed: project.id.hashCode,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Divider(color: c.outlineVariant, height: 1),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        ref
                            .read(projectsControllerProvider.notifier)
                            .setActiveProject(project.id);
                        context.go('/workspace');
                      },
                      borderRadius: BorderRadius.circular(
                        CadenceSpacing.radiusDefault,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.play_arrow, size: 17, color: c.accent),
                            const SizedBox(width: 4),
                            Text(
                              'Resume',
                              style: CadenceTypography.labelLg.copyWith(
                                color: c.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        ref
                            .read(projectsControllerProvider.notifier)
                            .setActiveProject(project.id);
                        context.go('/github');
                      },
                      borderRadius: BorderRadius.circular(
                        CadenceSpacing.radiusDefault,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.commit,
                              size: 17,
                              color: c.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'GitHub',
                              style: CadenceTypography.labelLg.copyWith(
                                color: c.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 32,
                    height: 32,
                    child: IconButton(
                      tooltip: l10n.t('moreActions'),
                      padding: EdgeInsets.zero,
                      onPressed: () =>
                          _showContextSheet(context, ref, project),
                      icon: Icon(
                        Icons.more_horiz,
                        size: 18,
                        color: c.onSurfaceVariant,
                      ),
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

  void _showContextSheet(
    BuildContext context,
    WidgetRef ref,
    ProjectRecord proj,
  ) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
        child: BottomSheetShell(
          title: proj.name,
          onClose: () => Navigator.of(ctx).pop(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: Icon(Icons.commit, color: c.onSurfaceVariant),
                  title: const Text('GitHub actions'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    ref
                        .read(projectsControllerProvider.notifier)
                        .setActiveProject(proj.id);
                    context.go('/github');
                  },
                ),
                ListTile(
                  leading: Icon(
                    Icons.remove_circle_outline,
                    color: c.onSurfaceVariant,
                  ),
                  title: Text(l10n.t('removeFromList')),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    await ref
                        .read(projectsControllerProvider.notifier)
                        .removeFromList(proj.id);
                  },
                ),
                ListTile(
                  leading: Icon(Icons.delete_outline, color: c.error),
                  title: Text(
                    l10n.t('deleteProjectFiles'),
                    style: TextStyle(color: c.error),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _confirmDelete(context, ref, proj);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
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
          style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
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

class _SparklinePainter extends CustomPainter {
  const _SparklinePainter({required this.color, required this.seed});

  final Color color;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path();
    final offsets = <double>[
      0.78,
      0.62,
      0.70,
      0.38,
      0.50,
      0.22,
      0.30,
    ];
    final shift = seed.abs() % 3;
    for (var i = 0; i < offsets.length; i++) {
      final x = (i / (offsets.length - 1)) * size.width;
      final y = offsets[(i + shift) % offsets.length] * size.height;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.seed != seed;
}

class _ProjectsGoalsSection extends ConsumerWidget {
  const _ProjectsGoalsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final goalState = ref.watch(goalControllerProvider);
    final interrupted = goalState.interruptedGoal;
    final goals = goalState.goals;

    if (goals.isEmpty && interrupted == null) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.flag_outlined, size: 17, color: c.modeGoal),
            const SizedBox(width: 6),
            Text(
              l10n.t('goalGoals'),
              style: CadenceTypography.titleSm.copyWith(color: c.onSurface),
            ),
            const Spacer(),
            TextButton(
              onPressed: () => context.go('/settings/autopilot'),
              child: Text(
                l10n.t('goalAutopilotLimits'),
                style: CadenceTypography.labelSm.copyWith(color: c.accent),
              ),
            ),
          ],
        ),
        if (interrupted != null) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.modeGoalContainer,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
              border: Border.all(color: c.modeGoal),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.t('goalInterruptedBanner'),
                        style: CadenceTypography.titleSm.copyWith(
                          color: c.onModeGoalContainer,
                        ),
                      ),
                      Text(
                        interrupted.goal,
                        style: CadenceTypography.bodySm.copyWith(
                          color: c.onModeGoalContainer,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => ref
                      .read(goalControllerProvider.notifier)
                      .discardGoal(interrupted.id),
                  child: Text(
                    l10n.t('goalDiscard'),
                    style: TextStyle(color: c.onModeGoalContainer),
                  ),
                ),
                CadenceButton(
                  label: l10n.t('goalResume'),
                  onPressed: () {
                    ref
                        .read(goalControllerProvider.notifier)
                        .resumeGoal(interrupted.id);
                    context.go('/chat');
                  },
                ),
              ],
            ),
          ),
        ],
        for (final g in goals.take(5))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _GoalSummaryCard(goal: g),
          ),
      ],
    );
  }
}

class _GoalSummaryCard extends ConsumerWidget {
  const _GoalSummaryCard({required this.goal});

  final GoalRecord goal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final (label, tone) = goalStatusBadge(goal.status);

    return Material(
      color: c.surfaceContainerLow,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
      child: InkWell(
        onTap: () => context.go(
          goal.status == GoalStatus.done
              ? '/goals/${goal.id}/summary'
              : '/goals/${goal.id}/activity',
        ),
        onLongPress: () => _showGoalActions(context, ref),
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(
              color: goal.status == GoalStatus.blocked
                  ? c.warning
                  : (goal.status == GoalStatus.running
                        ? c.modeGoal
                        : c.outlineVariant),
            ),
          ),
          child: Row(
            children: [
              GoalProgressRing(
                completed: goal.completedTaskCount,
                total: goal.totalTaskCount,
                size: 42,
                strokeWidth: 4,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      goal.goal,
                      style: CadenceTypography.titleSm.copyWith(
                        color: c.onSurface,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    CadenceStatusChip(label: label, tone: tone),
                  ],
                ),
              ),
              if (goal.status == GoalStatus.blocked)
                TextButton(
                  onPressed: () => context.go('/goals/${goal.id}/approvals'),
                  child: Text(l10n.t('commonApprove')),
                )
              else if (goal.status == GoalStatus.paused)
                TextButton(
                  onPressed: () => ref
                      .read(goalControllerProvider.notifier)
                      .resumeGoal(goal.id),
                  child: Text(l10n.t('goalResume')),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showGoalActions(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final notifier = ref.read(goalControllerProvider.notifier);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
        child: BottomSheetShell(
          title: 'Goal actions',
          onClose: () => Navigator.of(ctx).pop(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.play_arrow),
                  title: Text(l10n.t('goalResume')),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    notifier.resumeGoal(goal.id);
                    context.go('/chat');
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.download_outlined),
                  title: Text(l10n.t('goalExportLogs')),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    await notifier.exportLogsZip(goal.id);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.chat_outlined),
                  title: const Text('View in chat'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    context.go('/chat');
                  },
                ),
                ListTile(
                  leading: Icon(
                    Icons.delete_outline,
                    color: context.cadence.error,
                  ),
                  title: Text(
                    l10n.t('goalDiscard'),
                    style: TextStyle(color: context.cadence.error),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    notifier.discardGoal(goal.id);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
