import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/quality/worker_watchdog.dart';

/// Stitch Screen: **Diagnostics** (`Settings → Diagnostics`, §2).
class DiagnosticsScreen extends StatelessWidget {
  const DiagnosticsScreen({
    super.key,
    this.watchdogEvents = const [],
    this.crashEntries = const [],
    this.onExportZip,
  });

  final List<DiagnosticSnapshot> watchdogEvents;
  final List<Map<String, dynamic>> crashEntries;
  final VoidCallback? onExportZip;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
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
            if (onExportZip != null)
              CadenceButton(
                label: 'Export .zip',
                icon: Icons.folder_zip_outlined,
                onPressed: onExportZip,
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Watchdog events (${watchdogEvents.length})',
          style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
        ),
        const SizedBox(height: 6),
        if (watchdogEvents.isEmpty)
          const CadenceStateCard(
            title: 'No hangs detected',
            description: 'Worker heartbeats are healthy.',
            badgeTone: CadenceChipTone.success,
          )
        else
          for (final ev in watchdogEvents)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: CadenceStateCard(
                title: '${ev.workerId} · ${ev.taskId}',
                description: ev.reason,
                badgeLabel: ev.blockedAfterExhaustion
                    ? 'Blocked'
                    : 'Restart #${ev.restartAttempt}',
                badgeTone: ev.blockedAfterExhaustion
                    ? CadenceChipTone.error
                    : CadenceChipTone.warning,
              ),
            ),
        const SizedBox(height: 14),
        Text(
          'Crash logs (${crashEntries.length})',
          style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
        ),
        const SizedBox(height: 6),
        if (crashEntries.isEmpty)
          const CadenceStateCard(
            title: 'No uncaught crashes',
            description: 'Global error handler buffer is empty.',
            badgeTone: CadenceChipTone.neutral,
          ),
      ],
    );
  }
}
