import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/performance/low_ram_profile.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../core/widgets/hardening_widgets.dart';

/// Stitch Screen: **Performance** (`Settings → Performance`, Feature J).
class PerformanceSettingsScreen extends ConsumerWidget {
  const PerformanceSettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final profile = ref.watch(deviceProfileProvider);
    final ctrl = ref.read(deviceProfileProvider.notifier);
    final ramGb = (profile.totalRamMb / 1024).round();
    final tierName = profile.hardwareTier.name.toUpperCase();
    final lim = profile.limits;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            if (!embedded) ...[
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
                'Performance',
                style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PerformanceProfileChip(tier: tierName, ramLabel: '$ramGb GB RAM'),
              const SizedBox(height: 12),
              SegmentedButton<PerformanceMode>(
                segments: const [
                  ButtonSegment(value: PerformanceMode.auto, label: Text('Auto')),
                  ButtonSegment(value: PerformanceMode.full, label: Text('Full')),
                  ButtonSegment(value: PerformanceMode.saver, label: Text('Saver')),
                ],
                selected: {profile.mode},
                onSelectionChanged: (sel) => ctrl.setPerformanceMode(sel.first),
              ),
              const SizedBox(height: 6),
              Text(
                'Auto follows your device profile.',
                style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _CompareRow('Workers', 'Full: 4 · Auto(MID): 2 · Saver: 1'),
              _CompareRow('Tab autocomplete', 'Full: on · Auto: local only · Saver: off'),
              _CompareRow('RAG indexing', 'Full: continuous · Auto: batched · Saver: manual'),
              _CompareRow('Browser stream', 'Full: 1fps q60 · Saver: 0.5fps q50'),
              _CompareRow('Compaction at', 'Full: 80% · Saver: 70%'),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Under memory pressure DoDroide drops caches and pauses indexing automatically.',
                  style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
                ),
              ),
              if (lim.isSaverActive)
                const CadenceStatusChip(
                  label: 'Saver',
                  tone: CadenceChipTone.warning,
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Active now: ${profile.mode.name} (${lim.effectiveTier.name.toUpperCase()} rules · maxWorkers=${lim.maxWorkers})',
          style: CadenceTypography.monoSm.copyWith(color: c.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _CompareRow extends StatelessWidget {
  const _CompareRow(this.label, this.values);

  final String label;
  final String values;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: CadenceTypography.titleSm.copyWith(color: c.onSurface)),
          const SizedBox(height: 2),
          Text(
            values,
            style: CadenceTypography.monoSm.copyWith(
              color: c.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}
