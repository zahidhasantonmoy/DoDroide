import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/trust/learnings_store.dart';

/// Stitch Screen: **Agent Memory** (`LEARNINGS.md` viewer, §6).
class AgentMemoryScreen extends StatefulWidget {
  const AgentMemoryScreen({
    super.key,
    required this.entries,
    this.autoLearnEnabled = true,
    this.onToggleAutoLearn,
    this.onTogglePin,
    this.onDelete,
    this.onAddNote,
  });

  final List<LearningEntry> entries;
  final bool autoLearnEnabled;
  final ValueChanged<bool>? onToggleAutoLearn;
  final ValueChanged<String>? onTogglePin;
  final ValueChanged<String>? onDelete;
  final ValueChanged<String>? onAddNote;

  @override
  State<AgentMemoryScreen> createState() => _AgentMemoryScreenState();
}

class _AgentMemoryScreenState extends State<AgentMemoryScreen> {
  final _noteCtrl = TextEditingController();

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Agent Memory (LEARNINGS.md)',
          style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Auto-learn'),
          subtitle: const Text(
            'Captures error→fix pairs, build quirks, and top journal learnings.',
          ),
          value: widget.autoLearnEnabled,
          onChanged: widget.onToggleAutoLearn,
        ),
        const SizedBox(height: 8),
        if (widget.onAddNote != null) ...[
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _noteCtrl,
                  decoration: const InputDecoration(
                    hintText: 'Note this for future goals…',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              CadenceButton(
                label: 'Add',
                onPressed: () {
                  final text = _noteCtrl.text.trim();
                  if (text.isEmpty) return;
                  _noteCtrl.clear();
                  widget.onAddNote!(text);
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        for (final sec in LearningsSections.all) ...[
          Text(
            sec,
            style: CadenceTypography.titleSm.copyWith(
              color: c.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          for (final e in widget.entries.where((x) => x.section == sec))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: c.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
                  border: Border.all(
                    color: e.pinned ? c.primary : c.outlineVariant,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        e.formatMarkdown(),
                        style: CadenceTypography.bodySm.copyWith(
                          color: c.onSurface,
                        ),
                      ),
                    ),
                    if (widget.onTogglePin != null)
                      IconButton(
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        onPressed: () => widget.onTogglePin!(e.id),
                        icon: Icon(
                          e.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                          size: 16,
                          color: e.pinned ? c.primary : c.onSurfaceVariant,
                        ),
                      ),
                    if (widget.onDelete != null)
                      IconButton(
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        onPressed: () => widget.onDelete!(e.id),
                        icon: Icon(Icons.delete_outline, size: 16, color: c.error),
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}
