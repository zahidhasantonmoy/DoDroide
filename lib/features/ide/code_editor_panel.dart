import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/cadence_theme.dart';
import '../config/config_repository.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../chat/chat_controller.dart';
import 'ide_controller.dart';
import 'syntax_highlight_controller.dart';

class CodeEditorPanel extends ConsumerStatefulWidget {
  const CodeEditorPanel({super.key, this.onOpenFilesDrawer});

  final VoidCallback? onOpenFilesDrawer;

  @override
  ConsumerState<CodeEditorPanel> createState() => _CodeEditorPanelState();
}

class _CodeEditorPanelState extends ConsumerState<CodeEditorPanel> {
  SyntaxHighlightController? _ctrl;
  String? _boundPath;
  int _lastExternalReloadSeq = 0;

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  void _syncController(BuildContext context, EditorTab tab, int reloadSeq) {
    final c = context.cadence;
    if (_ctrl == null) {
      _ctrl = SyntaxHighlightController(text: tab.content, colors: c);
      _boundPath = tab.relativePath;
      _lastExternalReloadSeq = reloadSeq;
    } else {
      _ctrl!.colors = c;
      if (_boundPath != tab.relativePath ||
          (reloadSeq != _lastExternalReloadSeq &&
              !tab.isDirty &&
              _ctrl!.text != tab.content)) {
        _ctrl!.text = tab.content;
        _boundPath = tab.relativePath;
        _lastExternalReloadSeq = reloadSeq;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final editorPrefs = ref.watch(editorPrefsProvider);
    final stateAsync = ref.watch(ideControllerProvider);

    return stateAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(child: Text(err.toString())),
      data: (state) {
        final tab = state.activeTab;
        if (tab == null) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: CadenceStateCard(
                  title: 'No file open',
                  description:
                      'Open the files drawer or press Ctrl+K to jump quickly.',
                  icon: Icons.code,
                  actions: [
                    if (widget.onOpenFilesDrawer != null)
                      CadenceButton(
                        label: 'Open Files',
                        icon: Icons.folder_open,
                        onPressed: widget.onOpenFilesDrawer,
                      ),
                  ],
                ),
              ),
            ),
          );
        }

        final reloadSeq = ref
            .read(ideControllerProvider.notifier)
            .externalReloadSeq;
        _syncController(context, tab, reloadSeq);
        final lineCount = '\n'.allMatches(tab.content).length + 1;

        return Column(
          children: [
            // Open tabs strip
            Container(
              height: 44,
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                border: Border(bottom: BorderSide(color: c.outlineVariant)),
              ),
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: state.openTabs.length,
                itemBuilder: (context, idx) {
                  final t = state.openTabs[idx];
                  final active = t.relativePath == tab.relativePath;
                  return InkWell(
                    onTap: () => ref
                        .read(ideControllerProvider.notifier)
                        .openFile(t.relativePath),
                    child: Container(
                      padding: const EdgeInsets.only(left: 12, right: 4),
                      decoration: BoxDecoration(
                        color: active ? c.surface : Colors.transparent,
                        border: Border(
                          right: BorderSide(color: c.outlineVariant),
                          bottom: BorderSide(
                            color: active ? c.accent : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          if (t.isDirty)
                            Container(
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                color: c.warning,
                                shape: BoxShape.circle,
                              ),
                            ),
                          Text(
                            t.fileName,
                            style: CadenceTypography.monoSm.copyWith(
                              color: active ? c.onSurface : c.onSurfaceVariant,
                            ),
                          ),
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            onPressed: () => ref
                                .read(ideControllerProvider.notifier)
                                .closeTab(t.relativePath),
                            icon: Icon(
                              Icons.close,
                              size: 14,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),

            if (tab.isLargeFileTruncated)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                color: c.warningContainer,
                child: Text(
                  'File exceeds 10 MB — read-only preview loaded to keep RAM safe.',
                  style: CadenceTypography.bodySm.copyWith(
                    color: c.onWarningContainer,
                  ),
                ),
              ),

            // Editor toolbar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: c.surfaceContainer,
                border: Border(bottom: BorderSide(color: c.outlineVariant)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${tab.relativePath} · $lineCount lines',
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Ask agent about this file',
                    color: c.surfaceContainerHigh,
                    onSelected: (choice) async {
                      final chat = ref.read(chatControllerProvider.notifier);
                      if (choice == 'gallery' || choice == 'camera') {
                        await chat.addImageAttachment(
                          fromCamera: choice == 'camera',
                        );
                        if (!context.mounted) return;
                        chat.sendMessage(
                          'Analyze the attached image together with @${tab.relativePath}',
                        );
                      } else {
                        chat.sendMessage(
                          'Review and fix any issues in @${tab.relativePath}',
                        );
                      }
                      if (context.mounted) context.go('/chat');
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'text',
                        child: Text('Ask agent about this file'),
                      ),
                      PopupMenuItem(
                        value: 'gallery',
                        child: Text('Ask + attach image (Gallery)'),
                      ),
                      PopupMenuItem(
                        value: 'camera',
                        child: Text('Ask + attach photo (Camera)'),
                      ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.auto_fix_high, size: 16, color: c.primary),
                          const SizedBox(width: 4),
                          Text(
                            'Ask Agent',
                            style: CadenceTypography.labelSm.copyWith(
                              color: c.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (tab.isDirty)
                    TextButton.icon(
                      onPressed: () => ref
                          .read(ideControllerProvider.notifier)
                          .saveTab(tab.relativePath),
                      icon: Icon(
                        Icons.save_outlined,
                        size: 16,
                        color: c.success,
                      ),
                      label: Text('Save', style: TextStyle(color: c.success)),
                    ),
                ],
              ),
            ),

            // Line-numbered code editor (keyboard never covers cursor line)
            Expanded(
              child: RepaintBoundary(
                child: Container(
                  color: c.surface,
                  padding: const EdgeInsets.all(8),
                  // editor.fontSize / editor.wordWrap, previously ignored.
                  // A TextField has no wrap switch, so turning wrapping off
                  // means giving it room to overflow and scrolling sideways.
                  child: _buildEditorField(
                    context,
                    tab: tab,
                    prefs: editorPrefs,
                    color: c.onSurface,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// The code field itself, honouring `editor.fontSize` and `editor.wordWrap`.
  ///
  /// With wrapping on, the field fills the pane and breaks long lines. With it
  /// off, the field is laid out wider than the pane inside a horizontal
  /// scroller, which is how a code editor is expected to behave.
  Widget _buildEditorField(
    BuildContext context, {
    required EditorTab tab,
    required EditorPrefs prefs,
    required Color color,
  }) {
    final style = CadenceTypography.monoMd.copyWith(
      color: color,
      height: 1.55,
      fontSize: prefs.fontSize,
    );

    Widget field({required bool expands}) => TextField(
      controller: _ctrl,
      readOnly: tab.isLargeFileTruncated,
      maxLines: null,
      expands: expands,
      scrollPadding: const EdgeInsets.only(bottom: 120),
      textAlignVertical: TextAlignVertical.top,
      keyboardType: TextInputType.multiline,
      onChanged: (val) => ref
          .read(ideControllerProvider.notifier)
          .updateTabContent(tab.relativePath, val),
      style: style,
      decoration: const InputDecoration(
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        filled: false,
        contentPadding: EdgeInsets.all(8),
      ),
    );

    if (prefs.wordWrap) return field(expands: true);

    // Roughly 200 columns at the chosen size: wide enough that typical code
    // does not wrap, without allocating an unbounded surface.
    final noWrapWidth = prefs.fontSize * 0.62 * 200;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: MediaQuery.sizeOf(context).width,
          maxWidth: noWrapWidth,
        ),
        child: field(expands: false),
      ),
    );
  }
}
