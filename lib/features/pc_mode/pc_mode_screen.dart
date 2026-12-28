import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_feedback.dart';
import '../../core/widgets/cadence_widgets.dart';
import 'pc_mode_controller.dart';
import 'qr_painter.dart';

/// Settings → PC Mode (Web Remote) management screen (§1, §2).
class PcModeScreen extends ConsumerWidget {
  const PcModeScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final st = ref.watch(pcModeControllerProvider);
    final ctrl = ref.read(pcModeControllerProvider.notifier);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            if (!embedded) ...[
              IconButton(
                tooltip: 'Back',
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
            ],
            Expanded(
              child: Text(
                l10n.t('pcModeTitle'),
                style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
              ),
            ),
            CadenceStatusChip(
              label: st.isRunning
                  ? l10n.t('pcModeRunning')
                  : l10n.t('pcModeStopped'),
              showDot: true,
              pulse: st.isRunning,
              tone: st.isRunning
                  ? CadenceChipTone.success
                  : CadenceChipTone.neutral,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          l10n.t('pcModeSubtitle'),
          style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
        ),
        const SizedBox(height: 14),

        // Main Toggle Card
        AnimatedContainer(
          duration: CadenceMotion.surfaceEnter,
          curve: CadenceMotion.standardCurve,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(
              color: st.isRunning ? c.success : c.outlineVariant,
            ),
            boxShadow: st.isRunning
                ? [
                    BoxShadow(
                      color: c.success.withValues(alpha: 0.14),
                      blurRadius: 16,
                    ),
                  ]
                : const [],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  l10n.t('pcModeToggle'),
                  style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                ),
                subtitle: Text(
                  st.isRunning
                      ? (st.serverUrl ?? '')
                      : 'Binds WiFi-only on port ${st.config.port}',
                  style: CadenceTypography.monoSm.copyWith(
                    color: st.isRunning ? c.success : c.onSurfaceVariant,
                  ),
                ),
                value: st.isRunning,
                onChanged: st.isBusy ? null : (v) => ctrl.toggleServer(v),
              ),
              if (st.serverUrl != null) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    CadenceButton(
                      label: 'Copy URL',
                      icon: Icons.copy,
                      variant: CadenceButtonVariant.secondary,
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: st.serverUrl!));
                        showCadenceToast(
                          context,
                          'URL copied to clipboard',
                          tone: CadenceToastTone.success,
                          icon: Icons.check_circle_outline,
                        );
                      },
                    ),
                    CadenceButton(
                      label: 'New code',
                      icon: Icons.refresh,
                      variant: CadenceButtonVariant.secondary,
                      onPressed: () {
                        ctrl.regeneratePairingCode();
                        showCadenceToast(
                          context,
                          'New pairing code generated',
                          tone: CadenceToastTone.sync,
                          icon: Icons.refresh_rounded,
                        );
                      },
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),

        if (st.error != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.errorContainer,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
              border: Border.all(color: c.error),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  st.error!,
                  style: CadenceTypography.bodySm.copyWith(
                    color: c.onErrorContainer,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Troubleshooting:\n• Connect phone & PC to the same WiFi network.\n• Disable AP / client isolation on your router or guest WiFi.\n• Turn off mobile-data-only mode.',
                  style: CadenceTypography.monoSm.copyWith(
                    color: c.onErrorContainer,
                  ),
                ),
              ],
            ),
          ),
        ],

        if (st.isRunning && st.pairingUrl != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: c.surfaceContainerLow,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
              border: Border.all(color: c.outlineVariant),
            ),
            child: Column(
              children: [
                Text(
                  l10n.t('pcModePairingCode'),
                  style: CadenceTypography.labelLg.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                SelectableText(
                  st.pairingCode,
                  style: CadenceTypography.headlineMd.copyWith(
                    color: c.onSurface,
                    letterSpacing: 6,
                  ),
                ),
                const SizedBox(height: 12),
                PairingQrCard(data: st.pairingUrl!),
                const SizedBox(height: 8),
                SelectableText(
                  st.pairingUrl!,
                  style: CadenceTypography.monoSm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  l10n.t('pcModeStopOnWifiChange'),
                  style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                ),
                subtitle: Text(
                  'The LAN is the trust boundary (default on).',
                  style: CadenceTypography.bodySm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
                value: st.config.stopOnWifiChange,
                onChanged: ctrl.setStopOnWifiChange,
              ),
              const Divider(),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  l10n.t('pcModeViewOnlyGlobal'),
                  style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                ),
                subtitle: Text(
                  'All browser viewers can watch Live Mirror but cannot send commands.',
                  style: CadenceTypography.bodySm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
                value: st.config.globalViewOnly,
                onChanged: ctrl.setGlobalViewOnly,
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Text(
                '${l10n.t('pcModeSessions')} (${st.sessions.length})',
                style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
              ),
            ),
            if (st.sessions.isNotEmpty)
              TextButton(
                onPressed: ctrl.revokeAllSessions,
                child: Text(
                  l10n.t('pcModeRevokeAll'),
                  style: TextStyle(color: c.error),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (st.sessions.isEmpty)
          Text(
            'No paired browser sessions yet.',
            style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
          )
        else
          for (final s in st.sessions)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
                  border: Border.all(
                    color: s.connected ? c.success : c.outlineVariant,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            s.deviceLabel,
                            style: CadenceTypography.titleMd.copyWith(
                              color: c.onSurface,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        CadenceStatusChip(
                          label: s.connected ? 'Live' : 'Offline',
                          tone: s.connected
                              ? CadenceChipTone.success
                              : CadenceChipTone.neutral,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      s.userAgent.isEmpty ? 'Web Remote' : s.userAgent,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilterChip(
                          label: const Text('View-only'),
                          selected: s.viewOnly || st.config.globalViewOnly,
                          onSelected: st.config.globalViewOnly
                              ? null
                              : (v) => ctrl.setSessionViewOnly(s.id, v),
                        ),
                        TextButton.icon(
                          onPressed: () => ctrl.revokeSession(s.id),
                          icon: Icon(Icons.block, size: 16, color: c.error),
                          label: Text(
                            'Revoke',
                            style: TextStyle(color: c.error),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}
