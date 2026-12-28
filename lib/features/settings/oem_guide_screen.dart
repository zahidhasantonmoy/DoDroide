import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/performance/low_ram_profile.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../core/widgets/hardening_widgets.dart';
import '../../platform/background_channel.dart';

/// Stitch Screen: **Battery & autostart** (OEM Guide — Feature A).
class OemGuideScreen extends ConsumerStatefulWidget {
  const OemGuideScreen({super.key, this.embedded = false});

  final bool embedded;

  static ({String brandLabel, List<({String title, String subtitle, String? illustration})> steps})
      stepsForManufacturer(String rawManufacturer) {
    final m = rawManufacturer.toLowerCase();
    if (m.contains('xiaomi') || m.contains('redmi') || m.contains('poco')) {
      return (
        brandLabel: 'Xiaomi · HyperOS',
        steps: const [
          (
            title: 'Autostart — allow DoDroide',
            subtitle: 'Apps → Manage apps → DoDroide → Autostart ON',
            illustration: null,
          ),
          (
            title: 'Battery saver — set to No restrictions',
            subtitle: 'Prevents HyperOS from freezing Goal Mode workers overnight.',
            illustration: null,
          ),
          (
            title: 'Recent apps — lock DoDroide',
            subtitle: 'Swipe down on the DoDroide card in Recents → tap the lock icon.',
            illustration: 'Swipe down on DoDroide card → tap lock icon',
          ),
        ],
      );
    }
    if (m.contains('samsung')) {
      return (
        brandLabel: 'Samsung · One UI',
        steps: const [
          (
            title: 'Remove from Sleeping apps',
            subtitle: 'Battery → Background usage limits → Never sleeping apps → add DoDroide.',
            illustration: null,
          ),
          (
            title: 'Allow unrestricted battery',
            subtitle: 'App info → Battery → select Unrestricted.',
            illustration: null,
          ),
          (
            title: 'Pin in Recent apps',
            subtitle: 'Open Recents → tap DoDroide icon → Keep open.',
            illustration: 'Tap app icon in Recents → Keep open',
          ),
        ],
      );
    }
    if (m.contains('vivo') || m.contains('oppo') || m.contains('realme') || m.contains('oneplus')) {
      return (
        brandLabel: '${rawManufacturer[0].toUpperCase()}${rawManufacturer.substring(1)} · ColorOS / Funtouch',
        steps: const [
          (
            title: 'Allow autostart / auto-launch',
            subtitle: 'App management → DoDroide → Allow auto-launch.',
            illustration: null,
          ),
          (
            title: 'Allow high background battery usage',
            subtitle: 'Battery usage → Allow background activity.',
            illustration: null,
          ),
          (
            title: 'Lock in Recent apps',
            subtitle: 'Open Recents → tap menu on DoDroide → Lock.',
            illustration: 'Swipe down / menu → Lock DoDroide',
          ),
        ],
      );
    }
    if (m.contains('huawei') || m.contains('honor')) {
      return (
        brandLabel: 'Huawei / Honor · EMUI / MagicOS',
        steps: const [
          (
            title: 'App launch — manage manually',
            subtitle: 'Enable Auto-launch, Secondary launch, and Run in background.',
            illustration: null,
          ),
          (
            title: 'Battery optimization — allow',
            subtitle: 'Set DoDroide to Don’t allow optimization.',
            illustration: null,
          ),
          (
            title: 'Lock in Recent apps',
            subtitle: 'Pull down DoDroide card in Recents to lock it.',
            illustration: 'Pull down card → lock icon',
          ),
        ],
      );
    }
    return (
      brandLabel: 'Pixel / Stock Android',
      steps: const [
        (
          title: 'Battery optimization — Unrestricted',
          subtitle: 'Disable Doze restrictions so overnight goals keep executing.',
          illustration: null,
        ),
        (
          title: 'Keep foreground notification enabled',
          subtitle: 'Android uses the Goal progress notification to keep workers alive.',
          illustration: null,
        ),
      ],
    );
  }

  @override
  ConsumerState<OemGuideScreen> createState() => _OemGuideScreenState();
}

class _OemGuideScreenState extends ConsumerState<OemGuideScreen> {
  final _bgChannel = const BackgroundChannel();
  static const _systemChannel = MethodChannel('com.dodroide.app/system');
  bool _batteryUnrestricted = false;
  bool _infoDismissed = false;

  @override
  void initState() {
    super.initState();
    _refreshStatus();
  }

  Future<void> _refreshStatus() async {
    final ok = await _bgChannel.isIgnoringBatteryOptimizations();
    if (mounted) setState(() => _batteryUnrestricted = ok);
  }

  Future<void> _openOemAutostart(String manufacturer) async {
    try {
      await _systemChannel.invokeMethod<bool>('openOemAutostartSettings', {
        'manufacturer': manufacturer,
      });
    } catch (_) {
      await _bgChannel.requestIgnoreBatteryOptimizations();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final profile = ref.watch(deviceProfileProvider);
    final info = OemGuideScreen.stepsForManufacturer(profile.manufacturer);
    final passCount = _batteryUnrestricted ? info.steps.length : (info.steps.length - 1).clamp(0, info.steps.length);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            if (!widget.embedded) ...[
              IconButton(
                tooltip: 'Back',
                onPressed: () =>
                    context.canPop() ? context.pop() : context.go('/settings'),
                icon: Icon(Icons.arrow_back, color: c.onSurface),
              ),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: Text(
                'Battery & autostart',
                style: CadenceTypography.headlineMd.copyWith(
                  color: c.onSurface,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Re-check status',
              onPressed: _refreshStatus,
              icon: Icon(Icons.refresh, color: c.onSurfaceVariant),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(
              color: _batteryUnrestricted ? c.success : c.warning,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Keep goals running overnight',
                style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  CadenceStatusChip(
                    label: info.brandLabel,
                    tone: CadenceChipTone.primary,
                  ),
                  CadenceStatusChip(
                    label: '$passCount of ${info.steps.length} checks pass',
                    showDot: true,
                    tone: _batteryUnrestricted
                        ? CadenceChipTone.success
                        : CadenceChipTone.warning,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < info.steps.length; i++) ...[
          OemInstructionCard(
            stepNumber: i + 1,
            title: info.steps[i].title,
            subtitle: info.steps[i].subtitle,
            passed: i == 1 ? _batteryUnrestricted : null,
            illustrationPlaceholder: info.steps[i].illustration,
            actionLabel: 'Open settings',
            onAction: info.steps[i].illustration != null
                ? null
                : () async {
                    if (i == 0) {
                      await _openOemAutostart(profile.manufacturer);
                    } else {
                      await _bgChannel.requestIgnoreBatteryOptimizations();
                      await _refreshStatus();
                    }
                  },
          ),
          const SizedBox(height: 10),
        ],
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Battery optimization — Off',
                      style: CadenceTypography.titleSm.copyWith(
                        color: c.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _batteryUnrestricted ? 'Unrestricted' : 'Restricted',
                      style: CadenceTypography.monoSm.copyWith(
                        color: _batteryUnrestricted
                            ? c.onSuccessContainer
                            : c.onWarningContainer,
                      ),
                    ),
                  ],
                ),
              ),
              if (!_batteryUnrestricted)
                CadenceButton(
                  label: 'Fix',
                  onPressed: () async {
                    await _bgChannel.requestIgnoreBatteryOptimizations();
                    await _refreshStatus();
                  },
                ),
            ],
          ),
        ),
        if (!_infoDismissed) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: c.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
              border: Border.all(color: c.outlineVariant),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline, size: 16, color: c.onSurfaceVariant),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    "These steps keep the agent alive — they don't change permissions.",
                    style: CadenceTypography.bodySm.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Dismiss',
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  onPressed: () => setState(() => _infoDismissed = true),
                  icon: Icon(Icons.close, size: 15, color: c.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
