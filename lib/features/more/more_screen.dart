import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';

class MoreScreen extends ConsumerWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          l10n.t('navMore'),
          style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
        ),
        const SizedBox(height: 12),
        _MoreTile(
          icon: Icons.account_tree_outlined,
          label: 'GitHub',
          onTap: () => context.go('/github'),
        ),
        _MoreTile(
          icon: Icons.checklist_outlined,
          label: 'Plans & Build',
          onTap: () => context.go('/plan'),
        ),
        _MoreTile(
          icon: Icons.public,
          label: l10n.t('navBrowser'),
          onTap: () => context.go('/browser'),
        ),
        _MoreTile(
          icon: Icons.schedule,
          label: l10n.t('navTasks'),
          onTap: () => context.go('/tasks'),
        ),
        _MoreTile(
          icon: Icons.storage_outlined,
          label: l10n.t('storageTitle'),
          onTap: () => context.go('/storage'),
        ),
        _MoreTile(
          icon: Icons.hub_outlined,
          label: 'Extensions (MCP)',
          onTap: () => context.go('/settings/extensions'),
        ),
        _MoreTile(
          icon: Icons.health_and_safety_outlined,
          label: 'Permission Health Check',
          onTap: () => context.go('/settings/health'),
        ),
        _MoreTile(
          icon: Icons.rocket_launch_outlined,
          label: 'Setup Wizard',
          onTap: () => context.go('/setup'),
        ),
        _MoreTile(
          icon: Icons.settings_outlined,
          label: l10n.t('navSettings'),
          onTap: () => context.go('/settings'),
        ),
      ],
    );
  }
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: c.surfaceContainer,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
          child: Container(
            constraints: const BoxConstraints(
              minHeight: CadenceSpacing.touchTarget,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
              border: Border.all(color: c.outlineVariant),
            ),
            child: Row(
              children: [
                Icon(icon, size: 20, color: c.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: CadenceTypography.labelLg.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right, size: 20, color: c.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
