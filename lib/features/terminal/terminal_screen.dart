import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:xterm/xterm.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../chat/chat_controller.dart';
import 'terminal_controller.dart';

class TerminalScreen extends ConsumerWidget {
  const TerminalScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final state = ref.watch(terminalControllerProvider);
    final isTablet = MediaQuery.sizeOf(context).width >= 760;
    final active = state.activeTab;

    return Column(
      children: [
        // Top bar: tabs, +, font +/-, split view, Send Error to Agent
        Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            border: Border(bottom: BorderSide(color: c.outlineVariant)),
          ),
          child: Row(
            children: [
              Expanded(
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: state.tabs.length,
                  itemBuilder: (context, idx) {
                    final tab = state.tabs[idx];
                    final selected = tab.id == active?.id;
                    return InkWell(
                      onTap: () => ref
                          .read(terminalControllerProvider.notifier)
                          .selectTab(tab.id),
                      child: Container(
                        padding: const EdgeInsets.only(left: 12, right: 4),
                        decoration: BoxDecoration(
                          color: selected
                              ? c.surfaceContainer
                              : Colors.transparent,
                          border: Border(
                            right: BorderSide(color: c.outlineVariant),
                            bottom: BorderSide(
                              color: selected ? c.primary : Colors.transparent,
                              width: 2,
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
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
                                minWidth: 28,
                                minHeight: 28,
                              ),
                              onPressed: () => ref
                                  .read(terminalControllerProvider.notifier)
                                  .closeTab(tab.id),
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
              if (state.toolchain != null && isTablet) ...[
                CadenceStatusChip(
                  label: state.toolchain!.hasBash ? 'bash' : 'sh',
                  tone: CadenceChipTone.primary,
                ),
                const SizedBox(width: 6),
              ],
              IconButton(
                tooltip: 'New terminal tab',
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                onPressed: () =>
                    ref.read(terminalControllerProvider.notifier).openNewTab(),
                icon: Icon(Icons.add, size: 20, color: c.onSurface),
              ),
              IconButton(
                tooltip: 'Decrease font size',
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                onPressed: () => ref
                    .read(terminalControllerProvider.notifier)
                    .setFontSize(state.fontSize - 1),
                icon: Icon(Icons.remove, size: 18, color: c.onSurfaceVariant),
              ),
              IconButton(
                tooltip: 'Increase font size',
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                onPressed: () => ref
                    .read(terminalControllerProvider.notifier)
                    .setFontSize(state.fontSize + 1),
                icon: Icon(
                  Icons.text_increase,
                  size: 18,
                  color: c.onSurfaceVariant,
                ),
              ),
              if (isTablet && state.tabs.length >= 2)
                IconButton(
                  tooltip: 'Split view',
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  onPressed: () => ref
                      .read(terminalControllerProvider.notifier)
                      .toggleSplitView(),
                  icon: Icon(
                    Icons.vertical_split,
                    size: 18,
                    color: state.splitView ? c.primary : c.onSurfaceVariant,
                  ),
                ),
              IconButton(
                tooltip: 'Send error to Agent',
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                onPressed: active == null
                    ? null
                    : () {
                        final snippet = active.recentOutput.trim();
                        ref
                            .read(chatControllerProvider.notifier)
                            .sendMessage(
                              snippet.isEmpty
                                  ? 'Help me debug the last terminal command.'
                                  : 'Explain and fix this terminal output:\n```\n$snippet\n```',
                            );
                        context.go('/chat');
                      },
                icon: Icon(Icons.auto_fix_high, size: 18, color: c.warning),
              ),
            ],
          ),
        ),

        // Terminal pane(s)
        Expanded(
          child: RepaintBoundary(
            child: active == null
                ? Center(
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

        // Extra Key Row for touch devices
        Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            border: Border(top: BorderSide(color: c.outlineVariant)),
          ),
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: const [
              _ExtraKey(label: 'ESC', sequence: '\x1b'),
              _ExtraKey(label: 'TAB', sequence: '\t'),
              _ExtraKey(label: 'CTRL+C', sequence: '\x03'),
              _ExtraKey(label: 'CTRL+D', sequence: '\x04'),
              _ExtraKey(label: '↑', sequence: '\x1b[A'),
              _ExtraKey(label: '↓', sequence: '\x1b[B'),
              _ExtraKey(label: '←', sequence: '\x1b[D'),
              _ExtraKey(label: '→', sequence: '\x1b[C'),
              _ExtraKey(label: '/', sequence: '/'),
              _ExtraKey(label: '-', sequence: '-'),
              _ExtraKey(label: '|', sequence: '|'),
              _ExtraKey(label: '~', sequence: '~'),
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
      color: c.surface,
      padding: const EdgeInsets.all(4),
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

class _ExtraKey extends ConsumerWidget {
  const _ExtraKey({required this.label, required this.sequence});

  final String label;
  final String sequence;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: OutlinedButton(
        onPressed: () => ref
            .read(terminalControllerProvider.notifier)
            .sendExtraKey(sequence),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(44, 40),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          elevation: 0,
          backgroundColor: c.surfaceContainer,
          foregroundColor: c.onSurface,
          side: BorderSide(color: c.outlineVariant),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusXs),
          ),
        ),
        child: Text(label, style: CadenceTypography.monoSm),
      ),
    );
  }
}
