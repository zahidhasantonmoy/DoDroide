import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../config/config_editor_screen.dart';
import '../config/config_repository.dart';
import '../goal/autopilot_limits_screen.dart';
import '../pc_mode/pc_mode_screen.dart';
import '../setup/health_check_screen.dart';
import 'backup_restore_screen.dart';
import 'diagnostics_screen.dart';
import 'general_settings_screen.dart';
import 'models_keys_screen.dart';
import 'notification_settings_screen.dart';
import 'oem_guide_screen.dart';
import 'performance_settings_screen.dart';
import 'permissions_settings_screen.dart';
import 'usage_screen.dart';
import 'vault_redaction_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  String _section = 'config-editor';

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final isTablet = MediaQuery.sizeOf(context).width >= 760;
    final configErrors = ref.watch(
      configControllerProvider.select((s) => s.valueOrNull?.totalErrors ?? 0),
    );

    final sections = [
      (
        'config-editor',
        Icons.data_object,
        l10n.t('configEditorTitle'),
        configErrors > 0 ? '$configErrors' : null,
      ),
      ('storage', Icons.storage_outlined, l10n.t('storageTitle'), null),
      ('models', Icons.key_outlined, 'Models & keys', null),
      ('permissions', Icons.shield_outlined, 'Agent & permissions', null),
      ('autopilot', Icons.auto_awesome, 'Autopilot limits', null),
      ('pc-mode', Icons.laptop_chromebook, 'PC Mode (Web Remote)', null),
      ('hooks', Icons.webhook_outlined, 'Hooks Manager', null),
      ('skills', Icons.auto_fix_high_outlined, 'Skills Manager', null),
      ('memory', Icons.psychology_outlined, 'Agent Memory', null),
      ('notifications', Icons.notifications_outlined, 'Notifications', null),
      ('security', Icons.shield_outlined, 'Vault & redaction', null),
      ('backup', Icons.backup_outlined, 'Backup & restore', null),
      ('oem-guide', Icons.battery_saver_outlined, 'Battery & autostart', null),
      ('performance', Icons.speed_outlined, 'Performance', null),
      ('diagnostics', Icons.bug_report_outlined, 'Diagnostics', null),
      ('usage', Icons.data_usage_outlined, 'Usage', null),
      ('health', Icons.health_and_safety_outlined, 'Health check', null),
      ('lock', Icons.lock_outline, 'App Lock', null),
      ('setup', Icons.rocket_launch_outlined, 'Setup wizard', null),
      ('general', Icons.tune, 'General & appearance', null),
    ];

    if (!isTablet) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            l10n.t('navSettings'),
            style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
          ),
          const SizedBox(height: 12),
          for (final (id, icon, label, badge) in sections)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _SectionTile(
                icon: icon,
                label: label,
                badge: badge,
                selected: false,
                onTap: () {
                  if (id == 'config-editor') {
                    context.go('/settings/config-editor');
                  } else if (id == 'storage') {
                    context.go('/storage');
                  } else if (id == 'models') {
                    context.go('/settings/models');
                  } else if (id == 'permissions') {
                    context.go('/settings/permissions');
                  } else if (id == 'autopilot') {
                    context.go('/settings/autopilot');
                  } else if (id == 'pc-mode') {
                    context.go('/settings/pc-mode');
                  } else if (id == 'hooks') {
                    context.go('/settings/hooks');
                  } else if (id == 'skills') {
                    context.go('/settings/skills');
                  } else if (id == 'memory') {
                    context.go('/settings/memory');
                  } else if (id == 'notifications') {
                    context.go('/settings/notifications');
                  } else if (id == 'security') {
                    context.go('/settings/security');
                  } else if (id == 'backup') {
                    context.go('/settings/backup');
                  } else if (id == 'oem-guide') {
                    context.go('/settings/oem-guide');
                  } else if (id == 'performance') {
                    context.go('/settings/performance');
                  } else if (id == 'diagnostics') {
                    context.go('/settings/diagnostics');
                  } else if (id == 'usage') {
                    context.go('/settings/usage');
                  } else if (id == 'health') {
                    context.go('/settings/health');
                  } else if (id == 'lock') {
                    context.go('/lock');
                  } else if (id == 'setup') {
                    context.go('/setup');
                  } else if (id == 'general') {
                    context.go('/settings/general');
                  } else {
                    setState(() => _section = id);
                  }
                },
              ),
            ),
        ],
      );
    }

    return Row(
      children: [
        Container(
          width: 240,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            border: Border(right: BorderSide(color: c.outlineVariant)),
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 8,
                  ),
                  child: Text(
                    l10n.t('navSettings'),
                    style: CadenceTypography.headlineMd.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                for (final (id, icon, label, badge) in sections)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: _SectionTile(
                      icon: icon,
                      label: label,
                      badge: badge,
                      selected: _section == id,
                      onTap: () {
                        if (id == 'storage') {
                          context.go('/storage');
                        } else if (id == 'lock') {
                          context.go('/lock');
                        } else if (id == 'setup') {
                          context.go('/setup');
                        } else if (id == 'hooks') {
                          context.go('/settings/hooks');
                        } else if (id == 'skills') {
                          context.go('/settings/skills');
                        } else if (id == 'memory') {
                          context.go('/settings/memory');
                        } else {
                          setState(() => _section = id);
                        }
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: switch (_section) {
            'config-editor' => const ConfigEditorScreen(embedded: true),
            'models' => const ModelsKeysScreen(embedded: true),
            'permissions' => const PermissionsSettingsScreen(embedded: true),
            'autopilot' => const AutopilotLimitsScreen(embedded: true),
            'pc-mode' => const PcModeScreen(embedded: true),
            'notifications' => const NotificationSettingsScreen(),
            'security' => const VaultRedactionScreen(embedded: true),
            'backup' => const BackupRestoreScreen(embedded: true),
            'oem-guide' => const OemGuideScreen(embedded: true),
            'performance' => const PerformanceSettingsScreen(embedded: true),
            'diagnostics' => const DiagnosticsScreen(),
            'usage' => const UsageScreen(embedded: true),
            'health' => const HealthCheckScreen(embedded: true),
            'general' => const GeneralSettingsScreen(embedded: true),
            _ => const GeneralSettingsScreen(embedded: true),
          },
        ),
      ],
    );
  }
}

class _SectionTile extends StatelessWidget {
  const _SectionTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final fg = selected ? c.onPrimaryContainer : c.onSurface;
    return Material(
      color: selected ? c.primaryContainer : c.surfaceContainer,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
        child: Container(
          constraints: const BoxConstraints(
            minHeight: CadenceSpacing.touchTarget,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
            border: Border.all(color: selected ? c.primary : c.outlineVariant),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: selected ? fg : c.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: CadenceTypography.labelLg.copyWith(color: fg),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (badge != null)
                CadenceStatusChip(label: badge!, tone: CadenceChipTone.error),
            ],
          ),
        ),
      ),
    );
  }
}
