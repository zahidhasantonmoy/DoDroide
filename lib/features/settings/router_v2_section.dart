import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/router/router_v2_models.dart';
import '../pc_mode/pc_mode_controller.dart';

/// Settings → Models & routing section for Model Router v2 (§8).
class RouterV2Section extends ConsumerStatefulWidget {
  const RouterV2Section({super.key});

  @override
  ConsumerState<RouterV2Section> createState() => _RouterV2SectionState();
}

class _RouterV2SectionState extends ConsumerState<RouterV2Section> {
  final Map<String, String> _probeResults = {};

  Future<void> _testProvider(RouterProviderConfig p) async {
    setState(() => _probeResults[p.id] = 'Checking…');
    final ok = await ref.read(providerHealthMonitorProvider).probeProvider(p);
    if (!mounted) return;
    setState(() => _probeResults[p.id] = ok ? 'Healthy' : 'Offline');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final cfg = ref.watch(routerV2ConfigProvider);
    final health = ref.watch(providerHealthMonitorProvider);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surfaceContainer,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.t('routerV2Title'),
            style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
          ),
          const SizedBox(height: 4),
          Text(
            'Cloud FreeLLM pool + PC-hosted local servers (Ollama, LM Studio, llama.cpp) over WiFi + task_routes & escalation cascade.',
            style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              l10n.t('routerV2LocalFirst'),
              style: CadenceTypography.bodyMd.copyWith(color: c.onSurface),
            ),
            value: cfg.policy.localFirstWhenPcOnSameWifi,
            onChanged: (v) {
              ref.read(routerV2ConfigProvider.notifier).state = RouterV2Config(
                providers: cfg.providers,
                models: cfg.models,
                roles: cfg.roles,
                taskRoutes: cfg.taskRoutes,
                policy: cfg.policy.copyWith(localFirstWhenPcOnSameWifi: v),
                rotation: cfg.rotation,
                rotateOn: cfg.rotateOn,
              );
            },
          ),
          const SizedBox(height: 8),
          Text(
            'Providers',
            style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
          ),
          const SizedBox(height: 6),
          for (final p in cfg.providers)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: c.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
                  border: Border.all(color: c.outlineVariant),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 10,
                      color: p.isLocal
                          ? (health.isHealthy(p.id, defaultValue: false)
                                ? c.success
                                : c.onSurfaceVariant)
                          : c.success,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.label ?? p.id,
                            style: CadenceTypography.labelLg.copyWith(
                              color: c.onSurface,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            p.isLocal ? p.baseUrl : 'Cloud pool (${p.keysPool} keys)',
                            style: CadenceTypography.monoSm.copyWith(
                              color: c.onSurfaceVariant,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    if (_probeResults[p.id] != null)
                      CadenceStatusChip(
                        label: _probeResults[p.id]!,
                        tone: _probeResults[p.id] == 'Healthy'
                            ? CadenceChipTone.success
                            : CadenceChipTone.neutral,
                      ),
                    TextButton(
                      onPressed: () => _testProvider(p),
                      child: const Text('Test'),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),
          Text(
            'task_routes',
            style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
          ),
          const SizedBox(height: 6),
          for (final e in cfg.taskRoutes.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: c.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
                  border: Border.all(color: c.outlineVariant),
                ),
                child: Row(
                  children: [
                    Text(
                      e.key,
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        e.value.fallback != null
                            ? '→ ${e.value.model} (fallback: ${e.value.fallback})'
                            : '→ ${e.value.model}',
                        style: CadenceTypography.monoSm.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.right,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
