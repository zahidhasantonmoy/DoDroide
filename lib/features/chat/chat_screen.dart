import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/agent_loop.dart';
import 'chat_controller.dart';
import 'chat_markdown_view.dart';
import 'chat_models.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  bool _showContextStrip = false;

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _send() {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty) return;
    _inputCtrl.clear();
    ref.read(chatControllerProvider.notifier).sendMessage(text);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final state = ref.watch(chatControllerProvider);

    return Column(
      children: [
        // Ultra-thin active provider / switching strip (only shown when active)
        if (state.switchingStatus != null ||
            (state.isRunning && state.activeProviderLabel != null))
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            color: c.surfaceContainer,
            child: Row(
              children: [
                if (state.activeProviderLabel != null)
                  Flexible(
                    child: Text(
                      state.activeProviderLabel!,
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.primary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (state.switchingStatus != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      state.switchingStatus!,
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.warning,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ] else if (state.isRunning) ...[
                  const SizedBox(width: 8),
                  Text(
                    'Streaming…',
                    style: CadenceTypography.monoSm.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),

        // Waiting cooldown countdown banner
        if (state.waitingCooldownText != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            color: c.warningContainer,
            child: Text(
              state.waitingCooldownText!,
              style: CadenceTypography.monoSm.copyWith(
                color: c.onWarningContainer,
              ),
            ),
          ),

        // Rate-limit cooldown banner
        if (state.rateLimitCooldownSec > 0)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            color: c.warningContainer,
            child: Text(
              'All API keys rate limited · retry in ${state.rateLimitCooldownSec}s',
              style: CadenceTypography.monoSm.copyWith(
                color: c.onWarningContainer,
              ),
            ),
          ),

        // Message stream (gets maximum vertical space)
        Expanded(
          child: RepaintBoundary(
            child: state.messages.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 480),
                        child: CadenceStateCard(
                          title: 'Start a new session',
                          description:
                              'Ask DoDroide to inspect files, apply patches, or plan a refactor. Use /init, /compact, /undo, /learn.',
                          badgeLabel: state.mode.name.toUpperCase(),
                          badgeTone: CadenceChipTone.primary,
                          icon: Icons.smart_toy_outlined,
                          actions: [
                            CadenceButton(
                              label: '/init',
                              variant: CadenceButtonVariant.secondary,
                              onPressed: () => ref
                                  .read(chatControllerProvider.notifier)
                                  .sendMessage('/init'),
                            ),
                            CadenceButton(
                              label: '/compact',
                              variant: CadenceButtonVariant.secondary,
                              onPressed: () => ref
                                  .read(chatControllerProvider.notifier)
                                  .compactNow(),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.all(12),
                    itemCount: state.messages.length,
                    itemBuilder: (context, idx) =>
                        _MessageBubble(message: state.messages[idx]),
                  ),
          ),
        ),

        // Amber Approval Card (pauses agent tool execution)
        if (state.pendingApproval != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.warningContainer,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                border: Border.all(color: c.warning),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Approval needed: ${state.pendingApproval!.toolName}',
                    style: CadenceTypography.titleMd.copyWith(
                      color: c.onWarningContainer,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    state.pendingApproval!.summary,
                    style: CadenceTypography.monoSm.copyWith(
                      color: c.onWarningContainer,
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      CadenceButton(
                        label: 'Deny',
                        variant: CadenceButtonVariant.destructive,
                        onPressed: () => ref
                            .read(chatControllerProvider.notifier)
                            .resolvePendingApproval(false),
                      ),
                      const SizedBox(width: 8),
                      CadenceButton(
                        label: 'Approve',
                        icon: Icons.check,
                        onPressed: () => ref
                            .read(chatControllerProvider.notifier)
                            .resolvePendingApproval(true),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

        // Collapsible overflow context strip (opened by "⋯" chip)
        if (_showContextStrip)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              border: Border(top: BorderSide(color: c.outlineVariant)),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusXs),
                  onTap: () =>
                      ref.read(chatControllerProvider.notifier).compactNow(),
                  child: CadenceStatusChip(
                    label: '${state.tokenUsagePct}% · /compact',
                    tone: state.tokenUsagePct >= 80
                        ? CadenceChipTone.warning
                        : CadenceChipTone.neutral,
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Undo last edit',
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: state.undoCount > 0
                          ? () => ref
                                .read(chatControllerProvider.notifier)
                                .undoLast()
                          : null,
                      icon: Icon(
                        Icons.undo,
                        size: 18,
                        color: state.undoCount > 0
                            ? c.onSurface
                            : c.onSurfaceVariant,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Redo last edit',
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: () =>
                          ref.read(chatControllerProvider.notifier).redoLast(),
                      icon: Icon(
                        Icons.redo,
                        size: 18,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Clear session',
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        setState(() => _showContextStrip = false);
                        ref
                            .read(chatControllerProvider.notifier)
                            .clearSession();
                      },
                      icon: Icon(
                        Icons.delete_sweep_outlined,
                        size: 18,
                        color: c.error,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

        // Compact composer bar: [Mode ▾] [TextField] [⋯] [Send/Stop]
        Container(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            border: Border(top: BorderSide(color: c.outlineVariant)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _ModeDropdownChip(
                mode: state.mode,
                onChanged: (m) =>
                    ref.read(chatControllerProvider.notifier).setMode(m),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _inputCtrl,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: const InputDecoration(
                    hintText: 'Ask agent, @file, or /cmd…',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Context & actions',
                constraints: const BoxConstraints(minWidth: 36, minHeight: 38),
                padding: EdgeInsets.zero,
                onPressed: () =>
                    setState(() => _showContextStrip = !_showContextStrip),
                icon: Icon(
                  Icons.more_horiz,
                  size: 20,
                  color: _showContextStrip ? c.primary : c.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 2),
              if (state.isRunning)
                IconButton.filled(
                  tooltip: 'Stop',
                  style: IconButton.styleFrom(
                    backgroundColor: c.error,
                    foregroundColor: c.onError,
                    minimumSize: const Size(38, 38),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: () =>
                      ref.read(chatControllerProvider.notifier).stopRun(),
                  icon: const Icon(Icons.stop, size: 18),
                )
              else
                IconButton.filled(
                  tooltip: 'Send',
                  style: IconButton.styleFrom(
                    backgroundColor: c.primary,
                    foregroundColor: c.onPrimary,
                    minimumSize: const Size(38, 38),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: _send,
                  icon: const Icon(Icons.send, size: 18),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ModeDropdownChip extends StatelessWidget {
  const _ModeDropdownChip({required this.mode, required this.onChanged});

  final AgentMode mode;
  final ValueChanged<AgentMode> onChanged;

  static String _labelFor(AgentMode m) => switch (m) {
    AgentMode.fast => 'Fast',
    AgentMode.planning => 'Plan',
    AgentMode.ask => 'Ask',
  };

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return PopupMenuButton<AgentMode>(
      tooltip: 'Agent mode',
      color: c.surfaceContainerHigh,
      initialValue: mode,
      onSelected: onChanged,
      position: PopupMenuPosition.over,
      itemBuilder: (_) => const [
        PopupMenuItem(
          value: AgentMode.fast,
          child: Text('Fast — read, write & run'),
        ),
        PopupMenuItem(
          value: AgentMode.planning,
          child: Text('Plan — read-only & phased plan'),
        ),
        PopupMenuItem(
          value: AgentMode.ask,
          child: Text('Ask — answers only (web_fetch)'),
        ),
      ],
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: c.primaryContainer,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
          border: Border.all(color: c.primary),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _labelFor(mode),
              style: CadenceTypography.labelSm.copyWith(
                color: c.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.keyboard_arrow_down,
              size: 16,
              color: c.onPrimaryContainer,
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final isUser = message.role == ChatMessageRole.user;
    final isTool = message.role == ChatMessageRole.tool;
    final bg = switch (message.role) {
      ChatMessageRole.user => c.primaryContainer,
      ChatMessageRole.assistant => c.surfaceContainer,
      ChatMessageRole.tool =>
        message.isDenied ? c.errorContainer : c.surfaceContainerLow,
      ChatMessageRole.system => c.surfaceContainerHigh,
    };
    final fg = switch (message.role) {
      ChatMessageRole.user => c.onPrimaryContainer,
      ChatMessageRole.tool when message.isDenied => c.onErrorContainer,
      _ => c.onSurface,
    };

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        constraints: const BoxConstraints(maxWidth: 680),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
          border: Border.all(
            color: isUser
                ? c.primary
                : (message.isDenied ? c.error : c.outlineVariant),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isTool && message.toolName != null) ...[
              Text(
                'TOOL · ${message.toolName}',
                style: CadenceTypography.monoSm.copyWith(color: c.primary),
              ),
              const SizedBox(height: 4),
            ],
            if (message.role == ChatMessageRole.assistant)
              ChatMarkdownView(text: message.text, textColor: fg)
            else
              SelectableText(
                message.text,
                style:
                    (isTool
                            ? CadenceTypography.monoSm
                            : CadenceTypography.bodyMd)
                        .copyWith(color: fg),
              ),
            if (message.actionUrl != null) ...[
              const SizedBox(height: 8),
              CadenceButton(
                label: 'Open Browser',
                icon: Icons.public,
                variant: CadenceButtonVariant.secondary,
                onPressed: () => context.go('/browser'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
