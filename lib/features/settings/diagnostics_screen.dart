import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/performance/low_ram_profile.dart';
import '../../core/security/redactor.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../core/widgets/hardening_widgets.dart';
import '../../engine/diagnostics/network_probe_service.dart';
import '../../engine/quality/worker_watchdog.dart';

/// Stitch Screen: **Diagnostics (Live Logs & Probes)** (Feature H).
class DiagnosticsScreen extends ConsumerStatefulWidget {
  const DiagnosticsScreen({
    super.key,
    this.watchdogEvents = const [],
    this.crashEntries = const [],
    this.liveLogs = const [],
    this.probeResults = const [],
    this.onRunProbe,
    this.onQuickFix,
    this.onExportZip,
  });

  final List<DiagnosticSnapshot> watchdogEvents;
  final List<Map<String, dynamic>> crashEntries;
  final List<({String level, String area, String device, String summary, String detail})> liveLogs;
  final List<ProbeResult> probeResults;
  final VoidCallback? onRunProbe;
  final ValueChanged<String>? onQuickFix;
  final VoidCallback? onExportZip;

  @override
  ConsumerState<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends ConsumerState<DiagnosticsScreen> {
  String _levelFilter = 'all';
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final profile = ref.watch(deviceProfileProvider);
    final redactor = ref.watch(redactorProvider);
    final tierLabel = profile.isLowRam
        ? 'LOW'
        : profile.totalRamMb >= 7500
        ? 'HIGH'
        : 'MID';
    final ramGb = (profile.totalRamMb / 1024).round();

    final filteredLogs = widget.liveLogs.where((l) {
      if (_levelFilter != 'all' && l.level.toLowerCase() != _levelFilter) {
        return false;
      }
      if (_search.isNotEmpty) {
        final q = _search.toLowerCase();
        return l.summary.toLowerCase().contains(q) ||
            l.area.toLowerCase().contains(q) ||
            l.detail.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    const quickFixes = [
      (id: 'clear_index', label: 'Clear RAG index', destructive: true),
      (id: 'rebuild_index', label: 'Rebuild index', destructive: false),
      (id: 'reset_retry', label: 'Reset retryQ', destructive: true),
      (id: 'flush_compact', label: 'Flush compaction state', destructive: false),
      (id: 'rerun_battery', label: 'Re-run OEM battery check', destructive: false),
      (id: 'repair_pc', label: 'Re-pair PC session', destructive: false),
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Diagnostics',
                style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
              ),
            ),
            PerformanceProfileChip(tier: tierLabel, ramLabel: '$ramGb GB'),
          ],
        ),
        const SizedBox(height: 12),
        // Live Logs Section
        Text(
          'Live logs',
          style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final lvl in const ['all', 'error', 'warn', 'info'])
              ChoiceChip(
                label: Text(lvl.toUpperCase()),
                selected: _levelFilter == lvl,
                onSelected: (_) => setState(() => _levelFilter = lvl),
              ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          onChanged: (v) => setState(() => _search = v),
          decoration: const InputDecoration(
            hintText: 'Search redacted live logs…',
            prefixIcon: Icon(Icons.search, size: 18),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        if (filteredLogs.isEmpty)
          const CadenceStateCard(
            title: 'No matching log lines',
            description: 'Live events from workers, router, and git appear here (redacted).',
            badgeTone: CadenceChipTone.neutral,
          )
        else
          for (final l in filteredLogs)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: LogViewerRow(
                level: l.level,
                area: l.area,
                device: l.device,
                summary: redactor.redact(l.summary),
                detail: redactor.redact(l.detail),
              ),
            ),
        const SizedBox(height: 14),
        // Quick Fixes
        Text(
          'Quick fixes',
          style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final qf in quickFixes)
              CadenceButton(
                label: qf.label,
                icon: qf.destructive
                    ? Icons.shield_outlined
                    : Icons.build_outlined,
                variant: CadenceButtonVariant.secondary,
                onPressed: widget.onQuickFix == null
                    ? null
                    : () => widget.onQuickFix!(qf.id),
              ),
          ],
        ),
        const SizedBox(height: 14),
        // Network Probe
        Row(
          children: [
            Expanded(
              child: Text(
                'Network probe',
                style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
              ),
            ),
            if (widget.onRunProbe != null)
              TextButton.icon(
                onPressed: widget.onRunProbe,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Run probe again'),
              ),
          ],
        ),
        if (widget.probeResults.isEmpty)
          const CadenceStateCard(
            title: 'Probe not run yet',
            description: 'Tests router providers, GitHub, and PC session.',
            badgeTone: CadenceChipTone.neutral,
          )
        else
          for (final p in widget.probeResults)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: ListTile(
                dense: true,
                tileColor: c.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
                  side: BorderSide(color: c.outlineVariant),
                ),
                title: Text(p.name, style: CadenceTypography.bodyMd.copyWith(color: c.onSurface)),
                trailing: CadenceStatusChip(
                  label: p.statusLabel,
                  showDot: true,
                  tone: p.reachable
                      ? CadenceChipTone.success
                      : p.isRateLimited
                      ? CadenceChipTone.warning
                      : CadenceChipTone.neutral,
                ),
              ),
            ),
        const SizedBox(height: 14),
        // Watchdog & Crash summary
        Text(
          'Watchdog events (${widget.watchdogEvents.length}) · Crashes (${widget.crashEntries.length})',
          style: CadenceTypography.titleSm.copyWith(color: c.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        CadenceButton(
          label: 'Export diagnostic report (.zip)',
          icon: Icons.folder_zip_outlined,
          onPressed: widget.onExportZip,
        ),
        const SizedBox(height: 4),
        Text(
          'logs + snapshots + device info — redaction applied',
          textAlign: TextAlign.center,
          style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
        ),
      ],
    );
  }
}
