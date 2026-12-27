import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/goal/auditor.dart';
import 'goal_controller.dart';

/// Stitch Screen 7: **Goal Log Viewer** (`/goals/:id/logs`).
class GoalLogViewerScreen extends ConsumerStatefulWidget {
  const GoalLogViewerScreen({super.key, required this.goalId});

  final String goalId;

  @override
  ConsumerState<GoalLogViewerScreen> createState() =>
      _GoalLogViewerScreenState();
}

class _GoalLogViewerScreenState extends ConsumerState<GoalLogViewerScreen> {
  String _filter = 'All';
  String _query = '';
  final Set<int> _expanded = {};

  static const List<String> _filters = [
    'All',
    'Supervisor',
    'Verifier',
    'W1',
    'W2',
    'API calls',
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final goalState = ref.watch(goalControllerProvider);
    final logs = goalState.logs.where((e) {
      if (_filter != 'All' && e.source != _filter) return false;
      if (_query.isNotEmpty) {
        final q = _query.toLowerCase();
        return e.summary.toLowerCase().contains(q) ||
            e.detail.toLowerCase().contains(q) ||
            e.taskId.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return Stack(
      children: [
        Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              decoration: BoxDecoration(
                color: c.surfaceContainer,
                border: Border(bottom: BorderSide(color: c.outlineVariant)),
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => context.go('/chat'),
                    icon: Icon(Icons.arrow_back, color: c.onSurface),
                  ),
                  Expanded(
                    child: Text(
                      'Logs — ${widget.goalId}',
                      style: CadenceTypography.titleSm.copyWith(
                        color: c.onSurface,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.t('commonReset'),
                    onPressed: () =>
                        ref.read(goalControllerProvider.notifier).refreshGoals(),
                    icon: Icon(Icons.refresh, color: c.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final f in _filters)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(f),
                              selected: _filter == f,
                              onSelected: (_) => setState(() => _filter = f),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    onChanged: (v) => setState(() => _query = v.trim()),
                    decoration: const InputDecoration(
                      hintText: 'Search logs…',
                      isDense: true,
                      prefixIcon: Icon(Icons.search, size: 18),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: logs.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CadenceStateCard(
                          title: 'No log entries yet',
                          description:
                              'Supervisor decisions, Worker tool calls, Verifier verdicts, API retries, and truncations appear here.',
                          icon: Icons.article_outlined,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 80),
                      itemCount: logs.length,
                      itemBuilder: (context, idx) {
                        final entry = logs[idx];
                        final isExpanded = _expanded.contains(idx);
                        return _LogRow(
                          entry: entry,
                          expanded: isExpanded,
                          onToggle: () => setState(() {
                            if (isExpanded) {
                              _expanded.remove(idx);
                            } else {
                              _expanded.add(idx);
                            }
                          }),
                        );
                      },
                    ),
            ),
          ],
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.extended(
            backgroundColor: c.primary,
            foregroundColor: c.onPrimary,
            onPressed: goalState.isExporting
                ? null
                : () async {
                    final path = await ref
                        .read(goalControllerProvider.notifier)
                        .exportLogsZip(widget.goalId);
                    if (context.mounted && path != null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Exported: $path')),
                      );
                    }
                  },
            icon: const Icon(Icons.folder_zip_outlined, size: 18),
            label: const Text('.zip'),
          ),
        ),
      ],
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow({
    required this.entry,
    required this.expanded,
    required this.onToggle,
  });

  final GoalLogEntry entry;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final leftColor = entry.isError || entry.isRetry
        ? c.error
        : (entry.isTruncated ? c.warning : c.outlineVariant);
    final hh = entry.ts.hour.toString().padLeft(2, '0');
    final mm = entry.ts.minute.toString().padLeft(2, '0');
    final ss = entry.ts.second.toString().padLeft(2, '0');

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
        border: Border(
          top: BorderSide(color: c.outlineVariant),
          right: BorderSide(color: c.outlineVariant),
          bottom: BorderSide(color: c.outlineVariant),
          left: BorderSide(color: leftColor, width: 3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Text(
                    '$hh:$mm:$ss',
                    style: CadenceTypography.monoSm.copyWith(
                      color: c.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      entry.summary,
                      style: CadenceTypography.monoSm.copyWith(
                        color: entry.isError
                            ? c.onErrorContainer
                            : c.onSurface,
                        fontSize: 11.5,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (entry.isRetry)
                    const Padding(
                      padding: EdgeInsets.only(left: 4),
                      child: CadenceStatusChip(
                        label: 'retry',
                        tone: CadenceChipTone.warning,
                      ),
                    ),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 16,
                    color: c.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: c.surfaceContainerLowest,
                border: Border(top: BorderSide(color: c.outlineVariant)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SelectableText(
                    entry.detail,
                    style: CadenceTypography.monoSm.copyWith(
                      color: c.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: entry.detail));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Copied log entry')),
                        );
                      },
                      icon: const Icon(Icons.content_copy, size: 14),
                      label: const Text('Copy'),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
