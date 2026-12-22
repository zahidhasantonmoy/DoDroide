import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_alert_center.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';

final safeModeVisibleProvider = StateProvider<bool>((ref) => false);

class ProjectsPlaceholderScreen extends ConsumerStatefulWidget {
  const ProjectsPlaceholderScreen({super.key});

  @override
  ConsumerState<ProjectsPlaceholderScreen> createState() =>
      _ProjectsPlaceholderScreenState();
}

class _ProjectsPlaceholderScreenState
    extends ConsumerState<ProjectsPlaceholderScreen> {
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final safeMode = ref.watch(safeModeVisibleProvider);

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
                const SizedBox(width: 12),
                Text(
                  '0',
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
                  onPressed: () {
                    ref
                        .read(errorAlertCenterProvider.notifier)
                        .report(
                          category: ErrorCategory.storage,
                          severity: ErrorSeverity.info,
                          title: l10n.t('newProject'),
                          message:
                              'Phase 1 (Storage Manager) will enable creating projects in /DoDroide/projects/.',
                        );
                  },
                ),
                CadenceButton(
                  label: l10n.t('openFolder'),
                  icon: Icons.folder_open,
                  variant: CadenceButtonVariant.secondary,
                  onPressed: () {
                    ref
                        .read(errorAlertCenterProvider.notifier)
                        .report(
                          category: ErrorCategory.storage,
                          severity: ErrorSeverity.info,
                          title: l10n.t('openFolder'),
                          message:
                              'Phase 1 SAF picker will attach external folders here.',
                        );
                  },
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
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
            _FilterChipButton(
              label: l10n.t('filterAll'),
              selected: _filter == 'all',
              onTap: () => setState(() => _filter = 'all'),
            ),
            _FilterChipButton(
              label: l10n.t('filterRecent'),
              selected: _filter == 'recent',
              onTap: () => setState(() => _filter = 'recent'),
            ),
            _FilterChipButton(
              label: l10n.t('filterExternal'),
              selected: _filter == 'external',
              onTap: () => setState(() => _filter = 'external'),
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
                onPressed: () =>
                    ref.read(safeModeVisibleProvider.notifier).state = false,
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        CadenceStateCard(
          title: l10n.t('noProjectsTitle'),
          description: l10n.t('noProjectsBody'),
          badgeLabel: 'Phase 0 Ready',
          badgeTone: CadenceChipTone.primary,
          icon: Icons.folder_open,
        ),
      ],
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({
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
