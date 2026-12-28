import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/performance/low_ram_profile.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_feedback.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../pc_mode/pc_mode_controller.dart';
import '../setup/app_lock_controller.dart';

class GeneralSettingsScreen extends ConsumerWidget {
  const GeneralSettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final themeMode = ref.watch(themeModeProvider);
    final locale = ref.watch(localeProvider);
    final l10n = AppLocalizations.of(context);
    final profile = ref.watch(deviceProfileProvider);
    final lockState = ref.watch(appLockControllerProvider);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (!embedded) ...[
          Row(
            children: [
              IconButton(
                tooltip: 'Back',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/settings');
                  }
                },
                icon: Icon(Icons.arrow_back, color: c.onSurface),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  'General & appearance',
                  style: CadenceTypography.headlineMd.copyWith(
                    color: c.onSurface,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Theme',
                style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (mode, label) in [
                    (ThemeMode.dark, 'Dark'),
                    (ThemeMode.light, 'Light'),
                    (ThemeMode.system, 'System'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: themeMode == mode,
                      onSelected: (_) {
                        ref.read(themeModeProvider.notifier).state = mode;
                        ref
                            .read(pcModeControllerProvider.notifier)
                            .writeSettingFromPhone('theme', mode.name);
                        showCadenceToast(
                          context,
                          'Theme set to $label (synced to PC)',
                          tone: CadenceToastTone.sync,
                          icon: Icons.palette_outlined,
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Language. The delegate used to hardcode English and ignore the
        // requested locale, so this control had nothing to drive until now.
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.t('settingsLanguage'),
                style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (code, label) in [
                    ('en', l10n.t('settingsLanguageEnglish')),
                    ('bn', l10n.t('settingsLanguageBengali')),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: locale.languageCode == code,
                      onSelected: (_) {
                        ref.read(localeProvider.notifier).state = Locale(code);
                        ref
                            .read(pcModeControllerProvider.notifier)
                            .writeSettingFromPhone('language', code);
                        showCadenceToast(
                          context,
                          'Language set to $label (synced to PC)',
                          tone: CadenceToastTone.sync,
                          icon: Icons.translate_rounded,
                        );
                      },
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Also set by app.language in config.json.',
                style: CadenceTypography.bodySm.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'App Lock',
                      style: CadenceTypography.titleMd.copyWith(
                        color: c.onSurface,
                      ),
                    ),
                  ),
                  CadenceStatusChip(
                    label: lockState.enabled ? 'Enabled' : 'Disabled',
                    tone: lockState.enabled
                        ? CadenceChipTone.success
                        : CadenceChipTone.neutral,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Protect workspace and API keys with a salted PIN and biometric unlock.',
                style: CadenceTypography.bodySm.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (lockState.hasPin)
                    CadenceButton(
                      label: lockState.enabled ? 'Disable lock' : 'Enable lock',
                      variant: CadenceButtonVariant.secondary,
                      onPressed: () => ref
                          .read(appLockControllerProvider.notifier)
                          .setEnabled(!lockState.enabled),
                    ),
                  CadenceButton(
                    label: lockState.hasPin
                        ? 'Test App Lock'
                        : 'Set up in Wizard',
                    icon: Icons.lock_outline,
                    onPressed: () =>
                        context.go(lockState.hasPin ? '/lock' : '/setup'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Device Performance Profile',
                style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  CadenceStatusChip(
                    label: profile.isLowRam
                        ? 'Low-RAM Mode'
                        : 'Standard Profile',
                    tone: profile.isLowRam
                        ? CadenceChipTone.warning
                        : CadenceChipTone.success,
                  ),
                  CadenceStatusChip(
                    label: 'RAM: ${profile.totalRamMb} MB',
                    tone: CadenceChipTone.neutral,
                  ),
                  CadenceStatusChip(
                    label: 'Max tabs: ${profile.maxEditorTabs}',
                    tone: CadenceChipTone.neutral,
                  ),
                  CadenceStatusChip(
                    label: 'Max subagents: ${profile.maxSubagents}',
                    tone: CadenceChipTone.neutral,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
