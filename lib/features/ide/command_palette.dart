import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../chat/chat_controller.dart';

class PaletteCommand {
  const PaletteCommand({
    required this.label,
    required this.category,
    required this.icon,
    required this.onExecute,
  });

  final String label;
  final String category;
  final IconData icon;
  final VoidCallback onExecute;
}

class CommandPaletteDialog extends ConsumerStatefulWidget {
  const CommandPaletteDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const CommandPaletteDialog(),
    );
  }

  @override
  ConsumerState<CommandPaletteDialog> createState() =>
      _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends ConsumerState<CommandPaletteDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final commands = [
      PaletteCommand(
        label: 'Go to Projects',
        category: 'Navigate',
        icon: Icons.folder_outlined,
        onExecute: () => context.go('/projects'),
      ),
      PaletteCommand(
        label: 'Go to IDE Workspace',
        category: 'Navigate',
        icon: Icons.code,
        onExecute: () => context.go('/workspace'),
      ),
      PaletteCommand(
        label: 'Go to Agent Chat',
        category: 'Navigate',
        icon: Icons.smart_toy_outlined,
        onExecute: () => context.go('/chat'),
      ),
      PaletteCommand(
        label: 'Go to Terminal',
        category: 'Navigate',
        icon: Icons.terminal,
        onExecute: () => context.go('/terminal'),
      ),
      PaletteCommand(
        label: 'Go to Browser Agent',
        category: 'Navigate',
        icon: Icons.public,
        onExecute: () => context.go('/browser'),
      ),
      PaletteCommand(
        label: 'Go to GitHub',
        category: 'Navigate',
        icon: Icons.account_tree_outlined,
        onExecute: () => context.go('/github'),
      ),
      PaletteCommand(
        label: 'Go to Plans & Build',
        category: 'Navigate',
        icon: Icons.checklist_outlined,
        onExecute: () => context.go('/plan'),
      ),
      PaletteCommand(
        label: 'Go to Tasks & Scheduler',
        category: 'Navigate',
        icon: Icons.schedule,
        onExecute: () => context.go('/tasks'),
      ),
      PaletteCommand(
        label: 'Open Config Editor',
        category: 'Settings',
        icon: Icons.data_object,
        onExecute: () => context.go('/settings/config-editor'),
      ),
      PaletteCommand(
        label: 'Open Models & API Keys',
        category: 'Settings',
        icon: Icons.key_outlined,
        onExecute: () => context.go('/settings/models'),
      ),
      PaletteCommand(
        label: 'Open Storage Status',
        category: 'Settings',
        icon: Icons.storage_outlined,
        onExecute: () => context.go('/storage'),
      ),
      PaletteCommand(
        label: '/init — Generate project context',
        category: 'Slash',
        icon: Icons.auto_awesome_outlined,
        onExecute: () {
          ref.read(chatControllerProvider.notifier).sendMessage('/init');
          context.go('/chat');
        },
      ),
      PaletteCommand(
        label: '/compact — Compress chat context',
        category: 'Slash',
        icon: Icons.compress,
        onExecute: () {
          ref.read(chatControllerProvider.notifier).compactNow();
          context.go('/chat');
        },
      ),
      PaletteCommand(
        label: '/undo — Revert last agent edit',
        category: 'Slash',
        icon: Icons.undo,
        onExecute: () {
          ref.read(chatControllerProvider.notifier).undoLast();
          context.go('/chat');
        },
      ),
    ];

    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? commands
        : commands
              .where(
                (cmd) =>
                    cmd.label.toLowerCase().contains(q) ||
                    cmd.category.toLowerCase().contains(q),
              )
              .toList();

    return Dialog(
      backgroundColor: c.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusLg),
        side: BorderSide(color: c.outline),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 560),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                autofocus: true,
                onChanged: (v) => setState(() => _query = v),
                decoration: const InputDecoration(
                  hintText: 'Type a command or route…',
                  prefixIcon: Icon(Icons.search, size: 18),
                ),
              ),
            ),
            const Divider(),
            Expanded(
              child: ListView.builder(
                itemCount: filtered.length,
                itemBuilder: (context, idx) {
                  final cmd = filtered[idx];
                  return ListTile(
                    leading: Icon(cmd.icon, size: 18, color: c.primary),
                    title: Text(
                      cmd.label,
                      style: CadenceTypography.bodyMd.copyWith(
                        color: c.onSurface,
                      ),
                    ),
                    trailing: Text(
                      cmd.category,
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      cmd.onExecute();
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
