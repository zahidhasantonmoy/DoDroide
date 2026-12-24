import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../chat/chat_screen.dart';
import '../projects/projects_controller.dart';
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
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  String _phonePane = 'editor'; // editor | diff
  bool _tabletDiff = false;
  bool _panelExpanded = false;
  String _activePanelTab = 'terminal'; // terminal | problems | output

  void _openAgentSheet(String? activeFile) {
    final c = context.cadence;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: BottomSheetShell(
            title: 'DoDroide Agent',
            maxHeightFactor: 0.82,
            onClose: () => Navigator.of(ctx).pop(),
            leading: Icon(Icons.auto_awesome, size: 18, color: c.accent),
            child: Column(
              children: [
                if (activeFile != null && activeFile.isNotEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    color: c.surfaceContainerLow,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: CadenceStatusChip(
                        label: 'Send file context: $activeFile',
                        icon: Icons.description_outlined,
                        tone: CadenceChipTone.primary,
                      ),
                    ),
                  ),
                const Expanded(child: ChatScreen()),
              ],
            ),
          ),
        ),
      ),
    );
  }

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
    final activeTab = ref.watch(
      ideControllerProvider.select((s) => s.valueOrNull?.activeTab),
    );
    final activeProject = ref.watch(
      projectsControllerProvider.select((s) {
        final data = s.valueOrNull;
        if (data == null || data.activeProjectId == null) return null;
        for (final p in data.projects) {
          if (p.id == data.activeProjectId) return p;
        }
        return null;
      }),
    );

    if (!isTablet) {
      return Scaffold(
        key: _scaffoldKey,
        resizeToAvoidBottomInset: true,
        drawer: Drawer(
          width: (MediaQuery.sizeOf(context).width * 0.82).clamp(260.0, 310.0),
          backgroundColor: c.surfaceContainer,
          child: SafeArea(
            child: FileTreePanel(
              onFileOpened: () {
                _scaffoldKey.currentState?.closeDrawer();
                setState(() => _phonePane = 'editor');
              },
            ),
          ),
        ),
        body: Stack(
          children: [
            Column(
              children: [
                // Stitch Top Header + Open-file Breadcrumb
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: c.surfaceContainer,
                    border: Border(bottom: BorderSide(color: c.outlineVariant)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    activeProject?.name ?? 'Code',
                                    style: CadenceTypography.titleSm.copyWith(
                                      color: c.onSurface,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (activeProject != null) ...[
                                  const SizedBox(width: 8),
                                  GitBranchPill(branch: activeProject.branch),
                                ],
                              ],
                            ),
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
                      if (activeTab != null) ...[
                        const SizedBox(height: 4),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Text(
                            activeTab.relativePath.replaceAll('/', ' / '),
                            style: CadenceTypography.monoSm.copyWith(
                              color: c.onSurfaceVariant,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // Main Editor / Diff View
                Expanded(
                  child: _phonePane == 'diff'
                      ? const DiffReviewScreen()
                      : CodeEditorPanel(
                          onOpenFilesDrawer: () =>
                              _scaffoldKey.currentState?.openDrawer(),
                        ),
                ),

                // Collapsible Bottom Diagnostics / Terminal Panel
                _CollapsibleBottomPanel(
                  expanded: _panelExpanded,
                  activeTab: _activePanelTab,
                  onToggle: () =>
                      setState(() => _panelExpanded = !_panelExpanded),
                  onTabSelected: (tab) => setState(() {
                    _activePanelTab = tab;
                    _panelExpanded = true;
                  }),
                ),
              ],
            ),

            // Floating "Files" Pill on Right Edge
            Positioned(
              right: 12,
              top: activeTab != null ? 104 : 64,
              child: Material(
                color: c.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
                child: InkWell(
                  onTap: () => _scaffoldKey.currentState?.openDrawer(),
                  borderRadius: BorderRadius.circular(
                    CadenceSpacing.radiusFull,
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(
                        CadenceSpacing.radiusFull,
                      ),
                      border: Border.all(color: c.outlineVariant, width: 1),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.folder_open,
                          size: 15,
                          color: c.onSurfaceVariant,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          'Files',
                          style: CadenceTypography.labelSm.copyWith(
                            color: c.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Floating Sparkle Action Button bottom-right (opens Agent Chat Sheet)
            Positioned(
              right: 14,
              bottom: _panelExpanded ? 196 : 56,
              child: Material(
                color: c.primary,
                shape: const CircleBorder(),
                child: InkWell(
                  onTap: () => _openAgentSheet(activeTab?.fileName),
                  customBorder: const CircleBorder(),
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: c.accent, width: 1),
                    ),
                    child: Icon(
                      Icons.auto_awesome,
                      size: 22,
                      color: c.onPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Row(
      children: [
        Container(
          width: 248,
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
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: c.surfaceContainer,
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
                            : Icons.auto_awesome,
                        size: 18,
                        color: showChatDrawer ? c.accent : c.onSurfaceVariant,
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

class _CollapsibleBottomPanel extends StatelessWidget {
  const _CollapsibleBottomPanel({
    required this.expanded,
    required this.activeTab,
    required this.onToggle,
    required this.onTabSelected,
  });

  final bool expanded;
  final String activeTab;
  final VoidCallback onToggle;
  final ValueChanged<String> onTabSelected;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final tabs = [
      ('terminal', 'Terminal'),
      ('problems', 'Problems'),
      ('output', 'Output'),
    ];

    return Container(
      decoration: BoxDecoration(
        color: c.surfaceContainer,
        border: Border(top: BorderSide(color: c.outlineVariant)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              children: [
                for (final (key, label) in tabs)
                  Padding(
                    padding: const EdgeInsets.only(right: 14),
                    child: InkWell(
                      onTap: () => onTabSelected(key),
                      child: Container(
                        padding: const EdgeInsets.only(bottom: 3),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: activeTab == key
                                  ? c.accent
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                        ),
                        child: Text(
                          label,
                          style: CadenceTypography.labelSm.copyWith(
                            color: activeTab == key
                                ? c.onSurface
                                : c.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                const Spacer(),
                InkWell(
                  onTap: onToggle,
                  borderRadius: BorderRadius.circular(
                    CadenceSpacing.radiusDefault,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(
                      expanded ? Icons.expand_more : Icons.expand_less,
                      size: 20,
                      color: c.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (expanded)
            Container(
              width: double.infinity,
              height: 140,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.surfaceContainerLowest,
                border: Border(top: BorderSide(color: c.outlineVariant)),
              ),
              child: SingleChildScrollView(
                child: Text(
                  switch (activeTab) {
                    'problems' => 'No workspace problems detected.',
                    'output' => '[DoDroide] Ready for agent edits and builds.',
                    _ => r'$ Open Terminal tab for full interactive PTY.',
                  },
                  style: CadenceTypography.monoSm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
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
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
      child: Container(
        constraints: const BoxConstraints(minHeight: 30),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? c.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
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
