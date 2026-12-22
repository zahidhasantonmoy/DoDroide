import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../chat/chat_screen.dart';
import 'code_editor_panel.dart';
import 'diff_review_screen.dart';
import 'file_tree_panel.dart';
import 'ide_controller.dart';

class IdeWorkspaceScreen extends ConsumerStatefulWidget {
  const IdeWorkspaceScreen({super.key});

  @override
  ConsumerState<IdeWorkspaceScreen> createState() => _IdeWorkspaceScreenState();
}

class _IdeWorkspaceScreenState extends ConsumerState<IdeWorkspaceScreen> {
  String _phonePane = 'files'; // files | editor | diff
  bool _tabletDiff = false;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final isTablet = MediaQuery.sizeOf(context).width >= 600;
    final showChatDrawer = ref.watch(
      ideControllerProvider.select(
        (s) => s.valueOrNull?.showChatDrawer ?? false,
      ),
    );
    final diffCount = ref.watch(
      ideControllerProvider.select(
        (s) => s.valueOrNull?.pendingDiffs.length ?? 0,
      ),
    );

    if (!isTablet) {
      return Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: c.surfaceContainerLow,
              border: Border(bottom: BorderSide(color: c.outlineVariant)),
            ),
            child: Row(
              children: [
                _PaneChip(
                  label: 'Files',
                  selected: _phonePane == 'files',
                  onTap: () => setState(() => _phonePane = 'files'),
                ),
                const SizedBox(width: 6),
                _PaneChip(
                  label: 'Editor',
                  selected: _phonePane == 'editor',
                  onTap: () => setState(() => _phonePane = 'editor'),
                ),
                const SizedBox(width: 6),
                _PaneChip(
                  label: diffCount > 0 ? 'Diff ($diffCount)' : 'Diff',
                  selected: _phonePane == 'diff',
                  onTap: () => setState(() => _phonePane = 'diff'),
                ),
              ],
            ),
          ),
          Expanded(
            child: switch (_phonePane) {
              'files' => FileTreePanel(
                onFileOpened: () => setState(() => _phonePane = 'editor'),
              ),
              'diff' => const DiffReviewScreen(),
              _ => const CodeEditorPanel(),
            },
          ),
        ],
      );
    }

    return Row(
      children: [
        Container(
          width: 240,
          decoration: BoxDecoration(
            border: Border(right: BorderSide(color: c.outlineVariant)),
          ),
          child: const FileTreePanel(),
        ),
        Expanded(
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: c.surfaceContainerLow,
                  border: Border(bottom: BorderSide(color: c.outlineVariant)),
                ),
                child: Row(
                  children: [
                    _PaneChip(
                      label: 'Editor',
                      selected: !_tabletDiff,
                      onTap: () => setState(() => _tabletDiff = false),
                    ),
                    const SizedBox(width: 6),
                    _PaneChip(
                      label: diffCount > 0 ? 'Diff ($diffCount)' : 'Diff',
                      selected: _tabletDiff,
                      onTap: () => setState(() => _tabletDiff = true),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Toggle Chat Drawer',
                      constraints: const BoxConstraints(
                        minWidth: 38,
                        minHeight: 38,
                      ),
                      onPressed: () => ref
                          .read(ideControllerProvider.notifier)
                          .toggleChatDrawer(),
                      icon: Icon(
                        showChatDrawer
                            ? Icons.chevron_right
                            : Icons.smart_toy_outlined,
                        size: 18,
                        color: showChatDrawer ? c.primary : c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _tabletDiff
                    ? const DiffReviewScreen()
                    : const CodeEditorPanel(),
              ),
            ],
          ),
        ),
        if (showChatDrawer)
          Container(
            width: 340,
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: c.outlineVariant)),
            ),
            child: const ChatScreen(),
          ),
      ],
    );
  }
}

class _PaneChip extends StatelessWidget {
  const _PaneChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusXs),
      child: Container(
        constraints: const BoxConstraints(minHeight: 34),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? c.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusXs),
          border: Border.all(color: selected ? c.primary : c.outlineVariant),
        ),
        child: Text(
          label,
          style: CadenceTypography.labelSm.copyWith(
            color: selected ? c.onPrimaryContainer : c.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
