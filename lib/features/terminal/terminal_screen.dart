import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:xterm/xterm.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../chat/chat_controller.dart';
import '../projects/projects_controller.dart';
import 'terminal_controller.dart';

class TerminalScreen extends ConsumerStatefulWidget {
  const TerminalScreen({super.key});

  @override
  ConsumerState<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends ConsumerState<TerminalScreen> {
  bool _stickyCtrl = false;
  bool _stickyAlt = false;

  void _openAskAgentSheet(TerminalTabSession? active) {
    final c = context.cadence;
    final promptCtrl = TextEditingController();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: BottomSheetShell(
            title: 'Ask DoDroide Agent',
            onClose: () => Navigator.of(ctx).pop(),
            leading: Icon(Icons.auto_awesome, size: 18, color: c.accent),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CadenceStatusChip(
                    label: 'Terminal context: ${active?.title ?? 'shell'}',
                    icon: Icons.terminal,
                    tone: CadenceChipTone.primary,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: promptCtrl,
                          autofocus: true,
                          decoration: const InputDecoration(
                            hintText: 'Describe command to run…',
                            isDense: true,
                          ),
                          onSubmitted: (_) {
                            final text = promptCtrl.text.trim();
                            final snippet = active?.recentOutput.trim() ?? '';
                            Navigator.of(ctx).pop();
                            ref
                                .read(chatControllerProvider.notifier)
                                .sendMessage(
                                  text.isEmpty
                                      ? (snippet.isEmpty
                                            ? 'Help me debug the last terminal command.'
                                            : 'Explain and fix this terminal output:\n```\n$snippet\n```')
                                      : (snippet.isEmpty
                                            ? text
                                            : '$text\n\nTerminal output:\n```\n$snippet\n```'),
                                );
                            context.go('/chat');
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        tooltip: 'Send command request',
                        style: IconButton.styleFrom(
                          backgroundColor: c.primary,
                          foregroundColor: c.onPrimary,
                          minimumSize: const Size(42, 42),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              CadenceSpacing.radiusDefault,
                            ),
                          ),
                        ),
                        onPressed: () {
                          final text = promptCtrl.text.trim();
                          final snippet = active?.recentOutput.trim() ?? '';
                          Navigator.of(ctx).pop();
                          ref
                              .read(chatControllerProvider.notifier)
                              .sendMessage(
                                text.isEmpty
                                    ? (snippet.isEmpty
                                          ? 'Help me debug the last terminal command.'
                                          : 'Explain and fix this terminal output:\n```\n$snippet\n```')
                                    : (snippet.isEmpty
                                          ? text
                                          : '$text\n\nTerminal output:\n```\n$snippet\n```'),
                              );
                          context.go('/chat');
                        },
                        icon: const Icon(Icons.arrow_upward, size: 19),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _sendKey(String seq) {
    final notifier = ref.read(terminalControllerProvider.notifier);
    if (_stickyCtrl && seq.length == 1) {
      final code = seq.toLowerCase().codeUnitAt(0);
      if (code >= 97 && code <= 122) {
        notifier.sendExtraKey(String.fromCharCode(code - 96));
        setState(() => _stickyCtrl = false);
        return;
      }
    }
    if (_stickyAlt && seq.isNotEmpty) {
      notifier.sendExtraKey('\x1b$seq');
      setState(() => _stickyAlt = false);
      return;
    }
    notifier.sendExtraKey(seq);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final state = ref.watch(terminalControllerProvider);
    final isTablet = MediaQuery.sizeOf(context).width >= 760;
    final active = state.activeTab;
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

    return Column(
      children: [
        // Stitch Top Bar: Terminal icon + Project name + Kebab menu
        Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            border: Border(bottom: BorderSide(color: c.outlineVariant)),
          ),
          child: Row(
            children: [
              Icon(Icons.terminal, size: 19, color: c.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  activeProject?.name ?? 'Terminal',
                  style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (state.toolchain != null && isTablet) ...[
                CadenceStatusChip(
                  label: state.toolchain!.hasBash ? 'bash' : 'sh',
                  tone: CadenceChipTone.primary,
                ),
                const SizedBox(width: 6),
              ],
              IconButton(
                tooltip: 'Decrease font size',
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: EdgeInsets.zero,
                onPressed: () => ref
                    .read(terminalControllerProvider.notifier)
                    .setFontSize(state.fontSize - 1),
                icon: Icon(Icons.remove, size: 17, color: c.onSurfaceVariant),
              ),
              IconButton(
                tooltip: 'Increase font size',
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: EdgeInsets.zero,
                onPressed: () => ref
                    .read(terminalControllerProvider.notifier)
                    .setFontSize(state.fontSize + 1),
                icon: Icon(
                  Icons.text_increase,
                  size: 17,
                  color: c.onSurfaceVariant,
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Terminal options',
                color: c.surfaceContainerHigh,
                constraints: const BoxConstraints(minWidth: 230),
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.more_vert,
                  size: 20,
                  color: c.onSurfaceVariant,
                ),
                onSelected: (value) {
                  final notifier = ref.read(
                    terminalControllerProvider.notifier,
                  );
                  if (value == 'new') {
                    notifier.openNewTab();
                  } else if (value == 'split') {
                    notifier.toggleSplitView();
                  } else if (value == 'clear') {
                    notifier.sendExtraKey('\x0c');
                  } else if (value == 'kill_all') {
                    for (final t in List.of(state.tabs)) {
                      notifier.closeTab(t.id);
                    }
                  } else if (value == 'ask_agent') {
                    _openAskAgentSheet(active);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'new',
                    child: Text('New session'),
                  ),
                  if (isTablet && state.tabs.length >= 2)
                    PopupMenuItem(
                      value: 'split',
                      child: Text(
                        state.splitView ? 'Single view' : 'Split view',
                      ),
                    ),
                  const PopupMenuItem(value: 'clear', child: Text('Clear')),
                  PopupMenuItem(
                    value: 'kill_all',
                    child: Text(
                      'Kill all',
                      style: TextStyle(color: c.onErrorContainer),
                    ),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'ask_agent',
                    child: Row(
                      children: [
                        Icon(Icons.auto_awesome, size: 17, color: c.accent),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text('Ask agent to run a command'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        // Horizontally Scrollable Session Pill Strip
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            border: Border(bottom: BorderSide(color: c.outlineVariant)),
          ),
          child: Row(
            children: [
              Expanded(
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: state.tabs.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (context, idx) {
                    final tab = state.tabs[idx];
                    final selected = tab.id == active?.id;
                    return Material(
                      color: selected
                          ? c.surfaceContainerHighest
                          : c.surfaceContainer,
                      borderRadius: BorderRadius.circular(
                        CadenceSpacing.radiusDefault,
                      ),
                      child: InkWell(
                        onTap: () => ref
                            .read(terminalControllerProvider.notifier)
                            .selectTab(tab.id),
                        borderRadius: BorderRadius.circular(
                          CadenceSpacing.radiusDefault,
                        ),
                        child: Container(
                          padding: const EdgeInsets.only(left: 10, right: 4),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(
                              CadenceSpacing.radiusDefault,
                            ),
                            border: Border.all(
                              color: selected
                                  ? c.outlineVariant
                                  : Colors.transparent,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (selected) ...[
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: c.onSuccessContainer,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Text(
                                tab.title,
                                style: CadenceTypography.monoSm.copyWith(
                                  color: selected
                                      ? c.onSurface
                                      : c.onSurfaceVariant,
                                ),
                              ),
                              IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 26,
                                  minHeight: 26,
                                ),
                                onPressed: () => ref
                                    .read(terminalControllerProvider.notifier)
                                    .closeTab(tab.id),
                                icon: Icon(
                                  Icons.close,
                                  size: 13,
                                  color: c.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: 6),
              Material(
                color: c.surfaceContainer,
                borderRadius: BorderRadius.circular(
                  CadenceSpacing.radiusDefault,
                ),
                child: InkWell(
                  onTap: () => ref
                      .read(terminalControllerProvider.notifier)
                      .openNewTab(),
                  borderRadius: BorderRadius.circular(
                    CadenceSpacing.radiusDefault,
                  ),
                  child: const SizedBox(
                    width: 32,
                    height: 32,
                    child: Icon(Icons.add, size: 18),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Main Full-Width Dark Terminal (`#090C10`)
        Expanded(
          child: RepaintBoundary(
            child: active == null
                ? Container(
                    color: c.surfaceContainerLowest,
                    alignment: Alignment.center,
                    child: CadenceButton(
                      label: 'Open shell',
                      icon: Icons.terminal,
                      onPressed: () => ref
                          .read(terminalControllerProvider.notifier)
                          .openNewTab(),
                    ),
                  )
                : (isTablet && state.splitView && state.tabs.length >= 2)
                ? Row(
                    children: [
                      Expanded(
                        child: _TermPane(
                          session: state.tabs[0],
                          fontSize: state.fontSize,
                        ),
                      ),
                      Container(width: 1, color: c.outlineVariant),
                      Expanded(
                        child: _TermPane(
                          session: state.tabs[1],
                          fontSize: state.fontSize,
                        ),
                      ),
                    ],
                  )
                : _TermPane(session: active, fontSize: state.fontSize),
          ),
        ),

        // Two-Row Extra-Key Strip (Stitch 7-column grid)
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            border: Border(top: BorderSide(color: c.outlineVariant)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _GridExtraKey(label: 'Tab', onTap: () => _sendKey('\t')),
                  const SizedBox(width: 4),
                  _GridExtraKey(
                    label: 'Ctrl',
                    active: _stickyCtrl,
                    onTap: () => setState(() => _stickyCtrl = !_stickyCtrl),
                  ),
                  const SizedBox(width: 4),
                  _GridExtraKey(
                    label: 'Alt',
                    active: _stickyAlt,
                    onTap: () => setState(() => _stickyAlt = !_stickyAlt),
                  ),
                  const SizedBox(width: 4),
                  _GridExtraKey(label: '↑', onTap: () => _sendKey('\x1b[A')),
                  const SizedBox(width: 4),
                  _GridExtraKey(label: '↓', onTap: () => _sendKey('\x1b[B')),
                  const SizedBox(width: 4),
                  _GridExtraKey(label: '←', onTap: () => _sendKey('\x1b[D')),
                  const SizedBox(width: 4),
                  _GridExtraKey(label: '→', onTap: () => _sendKey('\x1b[C')),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  _GridExtraKey(label: '|', onTap: () => _sendKey('|')),
                  const SizedBox(width: 4),
                  _GridExtraKey(label: '~', onTap: () => _sendKey('~')),
                  const SizedBox(width: 4),
                  _GridExtraKey(label: '-', onTap: () => _sendKey('-')),
                  const SizedBox(width: 4),
                  _GridExtraKey(label: '"', onTap: () => _sendKey('"')),
                  const SizedBox(width: 4),
                  _GridExtraKey(label: '/', onTap: () => _sendKey('/')),
                  const SizedBox(width: 4),
                  _GridExtraKey(label: r'$', onTap: () => _sendKey(r'$')),
                  const SizedBox(width: 4),
                  _GridExtraKey(label: '&', onTap: () => _sendKey('&')),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TermPane extends StatelessWidget {
  const _TermPane({required this.session, required this.fontSize});

  final TerminalTabSession session;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      color: c.surfaceContainerLowest,
      padding: const EdgeInsets.all(6),
      child: TerminalView(
        session.terminal,
        textStyle: TerminalStyle(
          fontFamily: CadenceTypography.monoFamily,
          fontSize: fontSize,
        ),
      ),
    );
  }
}

class _GridExtraKey extends StatelessWidget {
  const _GridExtraKey({
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Expanded(
      child: Material(
        color: active ? c.primaryContainer : c.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
          child: Container(
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
              border: Border.all(
                color: active ? c.primary : c.outlineVariant,
                width: 1,
              ),
            ),
            child: Text(
              label,
              style: CadenceTypography.monoSm.copyWith(
                color: active ? c.onPrimaryContainer : c.onSurface,
                fontSize: 12,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
