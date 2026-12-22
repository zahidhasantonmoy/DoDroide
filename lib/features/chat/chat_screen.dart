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
        // Header: Mode Switch + Token Gauge + Undo / Clear
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            border: Border(bottom: BorderSide(color: c.outlineVariant)),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              _ModeSwitch(
                mode: state.mode,
                onChanged: (m) =>
                    ref.read(chatControllerProvider.notifier).setMode(m),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    onTap: () =>
                        ref.read(chatControllerProvider.notifier).compactNow(),
                    child: CadenceStatusChip(
                      label: '${state.tokenUsagePct}% · /compact',
                      tone: state.tokenUsagePct >= 80
                          ? CadenceChipTone.warning
                          : CadenceChipTone.neutral,
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Undo last edit',
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    onPressed: state.undoCount > 0
                        ? () => ref
                              .read(chatControllerProvider.notifier)
                              .undoLast()
                        : null,
                    icon: Icon(Icons.undo, size: 18, color: c.onSurfaceVariant),
                  ),
                  IconButton(
                    tooltip: 'Clear session',
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    onPressed: () => ref
                        .read(chatControllerProvider.notifier)
                        .clearSession(),
                    icon: Icon(
                      Icons.delete_sweep_outlined,
                      size: 18,
                      color: c.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        // Active provider & auto-wait status bar
        if (state.activeProviderLabel != null || state.switchingStatus != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            color: c.surfaceContainer,
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (state.activeProviderLabel != null)
                  CadenceStatusChip(
                    label: state.activeProviderLabel!,
                    icon: Icons.hub_outlined,
                    tone: CadenceChipTone.primary,
                  ),
                if (state.switchingStatus != null)
                  CadenceStatusChip(
                    label: state.switchingStatus!,
                    icon: Icons.swap_horiz,
                    tone: CadenceChipTone.warning,
                  )
                else if (state.isRunning)
                  Text(
                    'Streaming…',
                    style: CadenceTypography.monoSm.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),

        // Waiting cooldown countdown banner
        if (state.waitingCooldownText != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            color: c.warningContainer,
            child: Text(
              'All API keys rate limited · retry in ${state.rateLimitCooldownSec}s',
              style: CadenceTypography.monoSm.copyWith(
                color: c.onWarningContainer,
              ),
            ),
          ),

        // Message stream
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

        // Composer
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            border: Border(top: BorderSide(color: c.outlineVariant)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _inputCtrl,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: const InputDecoration(
                    hintText: 'Ask agent, @file, or /command…',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (state.isRunning)
                CadenceButton(
                  label: 'Stop',
                  icon: Icons.stop,
                  variant: CadenceButtonVariant.destructive,
                  onPressed: () =>
                      ref.read(chatControllerProvider.notifier).stopRun(),
                )
              else
                CadenceButton(
                  label: 'Send',
                  icon: Icons.send,
                  onPressed: _send,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ModeSwitch extends StatelessWidget {
  const _ModeSwitch({required this.mode, required this.onChanged});

  final AgentMode mode;
  final ValueChanged<AgentMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final items = [
      (AgentMode.fast, 'Fast'),
      (AgentMode.planning, 'Plan'),
      (AgentMode.ask, 'Ask'),
    ];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.surfaceContainer,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (m, label) in items)
            InkWell(
              onTap: () => onChanged(m),
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusXs),
              child: Container(
                constraints: const BoxConstraints(minHeight: 36),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: mode == m ? c.primaryContainer : Colors.transparent,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusXs),
                ),
                child: Text(
                  label,
                  style: CadenceTypography.labelSm.copyWith(
                    color: mode == m
                        ? c.onPrimaryContainer
                        : c.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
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
