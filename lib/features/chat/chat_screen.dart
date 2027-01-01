import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/i18n/app_localizations.dart';
import '../../engine/engine_controller.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/agent_loop.dart';
import '../browser/browser_controller.dart';
import '../goal/goal_chat_cards.dart';
import '../goal/goal_controller.dart';
import '../projects/projects_controller.dart';
import 'chat_controller.dart';
import 'chat_markdown_view.dart';
import 'chat_models.dart';
import 'slash_command_registry.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  bool _showContextStrip = false;
  bool _showSlashPalette = false;
  String _slashQuery = '';
  List<SlashCommandEntry> _skills = const [];

  @override
  void initState() {
    super.initState();
    _inputCtrl.addListener(_onInputChanged);
    Future.microtask(() async {
      if (!mounted) return;
      final skills = await ref
          .read(chatControllerProvider.notifier)
          .loadAvailableSkills();
      if (mounted) {
        setState(() => _skills = skills);
      }
    });
  }

  void _onInputChanged() {
    final text = _inputCtrl.text;
    final show = text.startsWith('/') && !text.contains(' ');
    if (show != _showSlashPalette || (show && text != _slashQuery)) {
      setState(() {
        _showSlashPalette = show;
        _slashQuery = text;
      });
    }
  }

  void _selectSlashCommand(SlashCommandEntry entry) {
    final immediate = const {
      '/init',
      '/undo',
      '/redo',
      '/compact',
      '/clear',
      '/pull',
      '/commit',
      '/push',
      '/connect',
    }.contains(entry.name);

    setState(() {
      _showSlashPalette = false;
      _slashQuery = '';
    });

    if (entry.name == '/connect') {
      _inputCtrl.clear();
      context.go('/github');
      return;
    }

    if (immediate) {
      _inputCtrl.clear();
      ref.read(chatControllerProvider.notifier).sendMessage(entry.name);
      return;
    }

    _inputCtrl.text = '${entry.name} ';
    _inputCtrl.selection = TextSelection.collapsed(
      offset: _inputCtrl.text.length,
    );
  }

  @override
  void dispose() {
    _inputCtrl.removeListener(_onInputChanged);
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _send() {
    final text = _inputCtrl.text.trim();
    final chatState = ref.read(chatControllerProvider);
    final goalState = ref.read(goalControllerProvider);
    final hasAttachments = chatState.pendingAttachments.isNotEmpty;
    if (text.isEmpty && !hasAttachments) return;
    _inputCtrl.clear();
    if (chatState.mode == AgentMode.goal) {
      final goalNotifier = ref.read(goalControllerProvider.notifier);
      if (goalState.isAutopilotRunning) {
        goalNotifier.submitInbox(text);
      } else {
        goalNotifier.startGoal(text);
      }
      return;
    }
    ref.read(chatControllerProvider.notifier).sendMessage(text);
  }

  void _showAttachSheet() {
    final c = context.cadence;
    final notifier = ref.read(chatControllerProvider.notifier);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: c.surfaceContainerHigh,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.insert_drive_file_outlined, color: c.primary),
              title: const Text('File'),
              subtitle: const Text('Any file type (text capped at 100 KB)'),
              onTap: () {
                Navigator.of(ctx).pop();
                notifier.addFileAttachment();
              },
            ),
            ListTile(
              leading: Icon(Icons.photo_library_outlined, color: c.primary),
              title: const Text('Image from Gallery'),
              subtitle: const Text('Send screenshot or photo to vision models'),
              onTap: () {
                Navigator.of(ctx).pop();
                notifier.addImageAttachment(fromCamera: false);
              },
            ),
            ListTile(
              leading: Icon(Icons.camera_alt_outlined, color: c.primary),
              title: const Text('Image from Camera'),
              subtitle: const Text('Capture a photo and attach it'),
              onTap: () {
                Navigator.of(ctx).pop();
                notifier.addImageAttachment(fromCamera: true);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final state = ref.watch(chatControllerProvider);

    ref.listen<ChatState>(chatControllerProvider, (prev, next) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      final prevLen = prev?.messages.length ?? 0;
      final nextLen = next.messages.length;
      final prevLastText = prev != null && prev.messages.isNotEmpty
          ? prev.messages.last.text
          : '';
      final nextLastText = next.messages.isNotEmpty
          ? next.messages.last.text
          : '';
      if (nextLen != prevLen || nextLastText.length != prevLastText.length) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scrollCtrl.hasClients) return;
          _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
        });
      }
    });

    final filteredSlash = _showSlashPalette
        ? SlashCommandRegistry.filter(_slashQuery, skills: _skills)
        : const <SlashCommandEntry>[];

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

    final (statusLabel, statusTone) = state.pendingApproval != null
        ? ('Waiting', CadenceChipTone.warning)
        : state.isRunning
        ? ('Working', CadenceChipTone.success)
        : ('Ready', CadenceChipTone.neutral);

    return Column(
      children: [
        // Contextual Chat Top Bar (Project | Branch | Status | Kebab)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            border: Border(bottom: BorderSide(color: c.outlineVariant)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        activeProject?.name ?? 'DoDroide',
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
              // Context window, short form: "8.2k/16k". Tap to compact.
              Tooltip(
                message:
                    '${state.tokenUsed} / ${state.tokenBudget} context tokens '
                    '(${state.tokenUsagePct}%) · tap to compact',
                child: InkWell(
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusXs),
                  onTap: () =>
                      ref.read(chatControllerProvider.notifier).compactNow(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 3,
                    ),
                    child: Text(
                      formatContextWindow(
                        state.tokenUsed,
                        state.tokenBudget,
                      ),
                      style: CadenceTypography.bodySm.copyWith(
                        color: state.tokenUsagePct >= 80
                            ? c.error
                            : state.tokenUsagePct >= 60
                            ? c.onSurface
                            : c.onSurfaceVariant,
                        fontWeight: state.tokenUsagePct >= 80
                            ? FontWeight.w700
                            : FontWeight.w500,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              CadenceStatusChip(
                label: statusLabel,
                showDot: true,
                tone: statusTone,
              ),
              const SizedBox(width: 2),
              PopupMenuButton<String>(
                tooltip: 'Chat options',
                color: c.surfaceContainerHigh,
                constraints: const BoxConstraints(minWidth: 180),
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.more_vert,
                  size: 19,
                  color: c.onSurfaceVariant,
                ),
                onSelected: (value) {
                  final notifier = ref.read(chatControllerProvider.notifier);
                  if (value == 'github') {
                    context.go('/github');
                  } else if (value == 'new') {
                    notifier.clearSession();
                  } else if (value == 'compact') {
                    notifier.compactNow();
                  } else if (value == 'undo') {
                    notifier.undoLast();
                  } else if (value == 'redo') {
                    notifier.redoLast();
                  } else if (value == 'context') {
                    setState(() => _showContextStrip = !_showContextStrip);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'github',
                    child: Text('GitHub'),
                  ),
                  const PopupMenuItem(
                    value: 'new',
                    child: Text('New chat'),
                  ),
                  PopupMenuItem(
                    value: 'compact',
                    child: Text('Compact (${state.tokenUsagePct}%)'),
                  ),
                  if (state.undoCount > 0)
                    const PopupMenuItem(
                      value: 'undo',
                      child: Text('Undo last edit'),
                    ),
                  const PopupMenuItem(
                    value: 'redo',
                    child: Text('Redo last edit'),
                  ),
                  const PopupMenuItem(
                    value: 'context',
                    child: Text('Context controls'),
                  ),
                ],
              ),
            ],
          ),
        ),

        // Ultra-thin active provider / switching strip (only shown when active)
        if (state.switchingStatus != null ||
            (state.isRunning && state.activeProviderLabel != null))
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
            color: c.surfaceContainerLow,
            child: Row(
              children: [
                if (state.activeProviderLabel != null)
                  Flexible(
                    child: Text(
                      state.activeProviderLabel!,
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.accent,
                        fontSize: 11,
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
                        color: c.onWarningContainer,
                        fontSize: 11,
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
                      fontSize: 11,
                    ),
                  ),
                ],
              ],
            ),
          ),

        // AGENTS.md hot-reload indicator — instruction files changed and the
        // new merge is already in effect for this turn.
        if (state.agentsMdNotice != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            color: c.primaryContainer,
            child: Row(
              children: [
                Icon(Icons.rule_folder_outlined, size: 14, color: c.onPrimaryContainer),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    state.agentsMdNotice!,
                    style: CadenceTypography.monoSm.copyWith(
                      color: c.onPrimaryContainer,
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => ref
                      .read(chatControllerProvider.notifier)
                      .dismissAgentsMdNotice(),
                  child: Icon(
                    Icons.close,
                    size: 14,
                    color: c.onPrimaryContainer,
                  ),
                ),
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
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                color: c.primaryContainer,
                                borderRadius: BorderRadius.circular(
                                  CadenceSpacing.radiusMd,
                                ),
                                border: Border.all(color: c.primary),
                              ),
                              child: Icon(
                                Icons.smart_toy_outlined,
                                size: 24,
                                color: c.onPrimaryContainer,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'What are we building?',
                              textAlign: TextAlign.center,
                              style: CadenceTypography.displayLgMobile
                                  .copyWith(color: c.onSurface),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Type / for skills',
                              style: CadenceTypography.bodySm.copyWith(
                                color: c.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 20),
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _StarterPromptChip(
                                  icon: Icons.bug_report_outlined,
                                  iconColor: c.onErrorContainer,
                                  label: 'Fix this bug',
                                  onTap: () => ref
                                      .read(chatControllerProvider.notifier)
                                      .sendMessage('Help me find and fix a bug in this project.'),
                                ),
                                _StarterPromptChip(
                                  icon: Icons.science_outlined,
                                  iconColor: c.onSuccessContainer,
                                  label: 'Add a test',
                                  onTap: () => ref
                                      .read(chatControllerProvider.notifier)
                                      .sendMessage('Add unit tests for the recent changes.'),
                                ),
                                _StarterPromptChip(
                                  icon: Icons.web_outlined,
                                  iconColor: c.onModePlanContainer,
                                  label: 'Build a landing page',
                                  onTap: () => ref
                                      .read(chatControllerProvider.notifier)
                                      .sendMessage('Build a clean responsive landing page.'),
                                ),
                                _StarterPromptChip(
                                  icon: Icons.terminal,
                                  iconColor: c.accent,
                                  label: '/init',
                                  onTap: () => ref
                                      .read(chatControllerProvider.notifier)
                                      .sendMessage('/init'),
                                ),
                                _StarterPromptChip(
                                  icon: Icons.compress,
                                  iconColor: c.onSurfaceVariant,
                                  label: '/compact',
                                  onTap: () => ref
                                      .read(chatControllerProvider.notifier)
                                      .compactNow(),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.all(14),
                    itemCount: state.messages.length,
                    itemBuilder: (context, idx) =>
                        _MessageBubble(message: state.messages[idx]),
                  ),
          ),
        ),

        // Live inline Browser Agent preview card (tap to open Browser tab).
        const _ChatBrowserPreviewCard(),

        // Interrupted run from a previous launch, offered for resume.
        if (!state.isRunning) const _ResumeRunCard(),

        // Prompts typed while the agent was busy.
        if (state.queuedPrompts.isNotEmpty) const _QueuedPromptsBar(),

        // Amber Approval Card (pauses agent tool execution)
        if (state.pendingApproval != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: c.warningContainer,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                border: Border.all(color: c.warning),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.verified_user_outlined,
                        size: 20,
                        color: c.onWarningContainer,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Approval needed: ${state.pendingApproval!.toolName}',
                              style: CadenceTypography.titleSm.copyWith(
                                color: c.onWarningContainer,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              state.pendingApproval!.summary,
                              style: CadenceTypography.monoSm.copyWith(
                                color: c.onWarningContainer,
                              ),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: CadenceButton(
                          label: 'Deny',
                          variant: CadenceButtonVariant.secondary,
                          onPressed: () => ref
                              .read(chatControllerProvider.notifier)
                              .resolvePendingApproval(false),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: CadenceButton(
                          label: 'Approve',
                          icon: Icons.check,
                          onPressed: () => ref
                              .read(chatControllerProvider.notifier)
                              .resolvePendingApproval(true),
                        ),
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

        // Floating slash command & skills palette above composer
        if (_showSlashPalette && filteredSlash.isNotEmpty)
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 220),
            decoration: BoxDecoration(
              color: c.surfaceContainerHigh,
              border: Border(top: BorderSide(color: c.primary)),
            ),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: filteredSlash.length,
              itemBuilder: (context, idx) {
                final entry = filteredSlash[idx];
                return InkWell(
                  onTap: () => _selectSlashCommand(entry),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Text(
                          entry.name,
                          style: CadenceTypography.monoSm.copyWith(
                            color: c.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            entry.description,
                            style: CadenceTypography.bodySm.copyWith(
                              color: c.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        CadenceStatusChip(
                          label: entry.source == SlashCommandSource.skill
                              ? 'skill'
                              : 'built-in',
                          tone: entry.source == SlashCommandSource.skill
                              ? CadenceChipTone.primary
                              : CadenceChipTone.neutral,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

        // Pending attachment chips above composer
        if (state.pendingAttachments.isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              border: Border(top: BorderSide(color: c.outlineVariant)),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final att in state.pendingAttachments)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: _AttachmentChip(
                        attachment: att,
                        onRemove: () => ref
                            .read(chatControllerProvider.notifier)
                            .removePendingAttachment(att.id),
                      ),
                    ),
                ],
              ),
            ),
          ),

        // Compact Stitch Modern composer bar: 2-row unified bordered card
        Builder(
          builder: (context) {
            final goalState = ref.watch(goalControllerProvider);
            final l10n = AppLocalizations.of(context);
            final isAutopilot = goalState.isAutopilotRunning;
            return Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              decoration: BoxDecoration(
                color: c.surfaceContainer,
                border: Border(top: BorderSide(color: c.outlineVariant)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (goalState.activeGoal != null &&
                      state.mode == AgentMode.goal) ...[
                    GoalChatCard(goal: goalState.activeGoal!),
                  ],
                  Container(
                    padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                    decoration: BoxDecoration(
                      color: c.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(
                        CadenceSpacing.radiusMd,
                      ),
                      border: Border.all(
                        color: state.isRunning ? c.primary : c.outlineVariant,
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextField(
                          controller: _inputCtrl,
                          minLines: 1,
                          maxLines: 4,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _send(),
                          style: CadenceTypography.bodyMd.copyWith(
                            color: c.onSurface,
                          ),
                          decoration: InputDecoration(
                            hintText: state.mode == AgentMode.goal
                                ? l10n.t('goalPlaceholder')
                                : 'Ask DoDroide anything about ${activeProject?.name ?? 'this project'}…',
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 2,
                              vertical: 4,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            _ModeDropdownChip(
                              mode: state.mode,
                              lockedLabel: isAutopilot
                                  ? l10n.t('goalAutopilotRunning')
                                  : null,
                              onChanged: (m) => ref
                                  .read(chatControllerProvider.notifier)
                                  .setMode(m),
                            ),
                            const SizedBox(width: 6),
                            _ComposerIconBtn(
                              tooltip: 'Skills menu (/)',
                              onPressed: state.isRunning
                                  ? null
                                  : () {
                                      _inputCtrl.text = '/';
                                      _inputCtrl.selection =
                                          const TextSelection.collapsed(
                                            offset: 1,
                                          );
                                    },
                              child: Text(
                                '/',
                                style: CadenceTypography.monoMd.copyWith(
                                  color: c.onSurface,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            _ComposerIconBtn(
                              tooltip: 'Attach file or image',
                              onPressed:
                                  state.isRunning ? null : _showAttachSheet,
                              child: Icon(
                                Icons.image_outlined,
                                size: 17,
                                color: c.onSurfaceVariant,
                              ),
                            ),
                            const Spacer(),
                            if (state.isRunning)
                              IconButton.filled(
                                tooltip: 'Stop',
                                style: IconButton.styleFrom(
                                  backgroundColor: c.error,
                                  foregroundColor: c.onError,
                                  minimumSize: const Size(36, 36),
                                  padding: EdgeInsets.zero,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      CadenceSpacing.radiusDefault,
                                    ),
                                  ),
                                ),
                                onPressed: () => ref
                                    .read(chatControllerProvider.notifier)
                                    .stopRun(),
                                icon: const Icon(Icons.stop, size: 18),
                              )
                            else
                              IconButton.filled(
                                tooltip: 'Send',
                                style: IconButton.styleFrom(
                                  backgroundColor: c.primary,
                                  foregroundColor: c.onPrimary,
                                  minimumSize: const Size(36, 36),
                                  padding: EdgeInsets.zero,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      CadenceSpacing.radiusDefault,
                                    ),
                                  ),
                                ),
                                onPressed: _send,
                                icon: const Icon(Icons.arrow_upward, size: 18),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _StarterPromptChip extends StatelessWidget {
  const _StarterPromptChip({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Material(
      color: c.surfaceContainerLow,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
            border: Border.all(color: c.outlineVariant, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: iconColor),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: CadenceTypography.labelLg.copyWith(color: c.onSurface),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ComposerIconBtn extends StatelessWidget {
  const _ComposerIconBtn({
    required this.tooltip,
    required this.onPressed,
    required this.child,
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: c.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
          child: Container(
            width: 38,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
              border: Border.all(color: c.outlineVariant, width: 1),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _ModeDropdownChip extends StatelessWidget {
  const _ModeDropdownChip({
    required this.mode,
    required this.onChanged,
    this.lockedLabel,
  });

  final AgentMode mode;
  final ValueChanged<AgentMode> onChanged;
  final String? lockedLabel;

  static String _labelFor(AgentMode m) => switch (m) {
    AgentMode.fast => 'Build',
    AgentMode.planning => 'Plan',
    AgentMode.ask => 'Ask',
    AgentMode.goal => 'Goal',
  };

  void _showModeSheet(BuildContext context) {
    if (lockedLabel != null) return;
    final c = context.cadence;
    final options = [
      (
        AgentMode.planning,
        'Plan',
        'Outline steps and inspect code without editing.',
        c.modePlan,
      ),
      (
        AgentMode.ask,
        'Ask',
        'Answer questions about files and terminal logs.',
        c.modeAsk,
      ),
      (
        AgentMode.fast,
        'Build',
        'Edit files, run commands, and auto-repair errors.',
        c.modeBuild,
      ),
      (
        AgentMode.goal,
        'Goal',
        'Autopilot: Supervisor, parallel Workers & blind Verifier.',
        c.modeGoal,
      ),
    ];

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
        child: BottomSheetShell(
          title: 'Select agent mode',
          onClose: () => Navigator.of(ctx).pop(),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (value, title, desc, dotColor) in options)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Material(
                      color: mode == value
                          ? c.surfaceContainerHighest
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(
                        CadenceSpacing.radiusDefault,
                      ),
                      child: InkWell(
                        onTap: () {
                          Navigator.of(ctx).pop();
                          onChanged(value);
                        },
                        borderRadius: BorderRadius.circular(
                          CadenceSpacing.radiusDefault,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 10,
                                height: 10,
                                margin: const EdgeInsets.only(top: 4),
                                decoration: BoxDecoration(
                                  color: dotColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      title,
                                      style: CadenceTypography.titleSm.copyWith(
                                        color: c.onSurface,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      desc,
                                      style: CadenceTypography.bodySm.copyWith(
                                        color: c.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (mode == value)
                                Icon(
                                  Icons.check,
                                  size: 18,
                                  color: c.accent,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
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
    final (bg, fg, border, dot) = switch (mode) {
      AgentMode.planning => (
        c.modePlanContainer,
        c.onModePlanContainer,
        c.modePlan,
        c.modePlan,
      ),
      AgentMode.ask => (
        c.modeAskContainer,
        c.onModeAskContainer,
        c.modeAsk,
        c.modeAsk,
      ),
      AgentMode.fast => (
        c.modeBuildContainer,
        c.onModeBuildContainer,
        c.modeBuild,
        c.modeBuild,
      ),
      AgentMode.goal => (
        c.modeGoalContainer,
        c.onModeGoalContainer,
        c.modeGoal,
        c.modeGoal,
      ),
    };

    return Tooltip(
      message: 'Agent mode',
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
        child: InkWell(
          onTap: () => _showModeSheet(context),
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusFull),
              border: Border.all(color: border, width: 1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Text(
                  lockedLabel ?? _labelFor(mode),
                  style: CadenceTypography.labelSm.copyWith(color: fg),
                ),
                if (lockedLabel == null) ...[
                  const SizedBox(width: 2),
                  Icon(Icons.expand_more, size: 15, color: fg),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatefulWidget {
  const _MessageBubble({required this.message});

  final ChatMessage message;

  @override
  State<_MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<_MessageBubble> {
  bool _toolExpanded = false;

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final c = context.cadence;
    final isUser = message.role == ChatMessageRole.user;
    final isTool = message.role == ChatMessageRole.tool;

    // Collapsible Stitch tool-call card
    if (isTool) {
      final hasError =
          message.isDenied || message.toolSteps.any((s) => s.isError);
      final isDone =
          !message.isInProgress &&
          !hasError &&
          message.toolSteps.every((s) => s.isDone);
      final badgeBg = hasError
          ? c.errorContainer
          : (isDone ? c.successContainer : c.surfaceContainerHigh);
      final badgeFg = hasError
          ? c.onErrorContainer
          : (isDone ? c.onSuccessContainer : c.onSurface);

      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: c.surfaceContainerLow,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
          border: Border.all(
            color: message.isDenied ? c.error : c.outlineVariant,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => setState(() => _toolExpanded = !_toolExpanded),
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: badgeBg,
                        borderRadius: BorderRadius.circular(
                          CadenceSpacing.radiusDefault,
                        ),
                      ),
                      child: message.isInProgress
                          ? Padding(
                              padding: const EdgeInsets.all(6),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: c.accent,
                              ),
                            )
                          : Icon(
                              message.toolName == 'browser_agent'
                                  ? Icons.language
                                  : (hasError
                                        ? Icons.error_outline
                                        : Icons.terminal),
                              size: 16,
                              color: badgeFg,
                            ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        message.toolName == 'browser_agent'
                            ? 'browser_agent'
                            : (message.toolName ?? 'tool'),
                        style: CadenceTypography.monoMd.copyWith(
                          color: c.onSurface,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isDone)
                      const Padding(
                        padding: EdgeInsets.only(right: 4),
                        child: CadenceStatusChip(
                          label: 'Done',
                          tone: CadenceChipTone.success,
                        ),
                      ),
                    Icon(
                      _toolExpanded ? Icons.expand_less : Icons.expand_more,
                      size: 20,
                      color: c.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
            AnimatedCrossFade(
              duration: CadenceMotion.accordionToggle,
              crossFadeState: _toolExpanded
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              firstChild: const SizedBox.shrink(),
              secondChild: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(
                      CadenceSpacing.radiusDefault,
                    ),
                    border: Border.all(color: c.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (message.toolSteps.isNotEmpty) ...[
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            for (final step in message.toolSteps)
                              CadenceStatusChip(
                                label: step.label,
                                icon: step.isError
                                    ? Icons.error_outline
                                    : (step.isDone
                                          ? Icons.check_circle_outline
                                          : Icons.timelapse),
                                tone: step.isError
                                    ? CadenceChipTone.error
                                    : (step.isDone
                                          ? CadenceChipTone.success
                                          : CadenceChipTone.primary),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],
                      SelectableText(
                        message.text,
                        style: CadenceTypography.monoSm.copyWith(
                          color: message.isDenied
                              ? c.onErrorContainer
                              : c.onSurfaceVariant,
                        ),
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
              ),
            ),
          ],
        ),
      );
    }

    final isAssistant = message.role == ChatMessageRole.assistant;
    final bg = switch (message.role) {
      ChatMessageRole.user => c.primary,
      ChatMessageRole.assistant => c.surfaceContainerLow,
      ChatMessageRole.tool => c.surfaceContainerLow,
      ChatMessageRole.system => c.surfaceContainerHigh,
    };
    final fg = switch (message.role) {
      ChatMessageRole.user => c.onPrimary,
      _ => c.onSurface,
    };
    final bubbleRadius = isUser
        ? const BorderRadius.only(
            topLeft: Radius.circular(CadenceSpacing.radiusMd),
            bottomLeft: Radius.circular(CadenceSpacing.radiusMd),
            bottomRight: Radius.circular(CadenceSpacing.radiusMd),
            topRight: Radius.circular(CadenceSpacing.radiusSm),
          )
        : BorderRadius.circular(CadenceSpacing.radiusMd);

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: isUser
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (isAssistant) ...[
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: c.primaryContainer,
                      borderRadius: BorderRadius.circular(
                        CadenceSpacing.radiusSm,
                      ),
                      border: Border.all(color: c.primary),
                    ),
                    child: Icon(
                      Icons.terminal,
                      size: 12,
                      color: c.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'DoDroide',
                    style: CadenceTypography.labelSm.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                  if (message.isInProgress) ...[
                    const SizedBox(width: 6),
                    Text(
                      'Streaming…',
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.accent,
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (isUser && message.attachments.isNotEmpty) ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.end,
              children: [
                for (final att in message.attachments)
                  _AttachmentChip(attachment: att),
              ],
            ),
            const SizedBox(height: 4),
          ],
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            constraints: BoxConstraints(
              maxWidth: isUser ? 320 : 680,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: bubbleRadius,
              border: Border.all(
                color: isUser ? c.primary : c.outlineVariant,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!isUser && message.attachments.isNotEmpty) ...[
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final att in message.attachments)
                        att.isImage &&
                                att.bytes != null &&
                                att.bytes!.isNotEmpty
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(
                                  CadenceSpacing.radiusDefault,
                                ),
                                child: Image.memory(
                                  att.bytes!,
                                  width: 84,
                                  height: 84,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) =>
                                      _AttachmentChip(attachment: att),
                                ),
                              )
                            : _AttachmentChip(attachment: att),
                    ],
                  ),
                  const SizedBox(height: 6),
                ],
                if (isAssistant)
                  ChatMarkdownView(text: message.text, textColor: fg)
                else
                  SelectableText(
                    message.text,
                    style: CadenceTypography.bodyMd.copyWith(color: fg),
                  ),
                if (isAssistant &&
                    message.text.contains('```dodroide-plan')) ...[
                  const SizedBox(height: 10),
                  CadenceButton(
                    label: 'Open Plan & Build',
                    icon: Icons.checklist_outlined,
                    onPressed: () => context.go('/plan'),
                  ),
                ],
                if (message.actionUrl != null) ...[
                  const SizedBox(height: 8),
                  CadenceButton(
                    label: 'Open Browser',
                    icon: Icons.public,
                    variant: CadenceButtonVariant.secondary,
                    onPressed: () => context.go('/browser'),
                  ),
                ],
                if (isAssistant && !message.isInProgress && message.text.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.only(top: 6),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(
                          color: c.outlineVariant.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          borderRadius: BorderRadius.circular(
                            CadenceSpacing.radiusSm,
                          ),
                          onTap: () {
                            Clipboard.setData(
                              ClipboardData(text: message.text),
                            );
                            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                              const SnackBar(
                                content: Text('Copied response'),
                                duration: Duration(seconds: 2),
                              ),
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.content_copy,
                                  size: 13,
                                  color: c.onSurfaceVariant,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Copy',
                                  style: CadenceTypography.labelSm.copyWith(
                                    color: c.onSurfaceVariant,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AttachmentChip extends StatelessWidget {
  const _AttachmentChip({required this.attachment, this.onRemove});

  final ChatAttachment attachment;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: c.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (attachment.isImage &&
              attachment.bytes != null &&
              attachment.bytes!.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.memory(
                attachment.bytes!,
                width: 28,
                height: 28,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    Icon(Icons.image_outlined, size: 18, color: c.primary),
              ),
            )
          else
            Icon(
              attachment.isImage
                  ? Icons.image_outlined
                  : Icons.insert_drive_file_outlined,
              size: 16,
              color: c.primary,
            ),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: Text(
              attachment.name,
              style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            attachment.sizeLabel,
            style: CadenceTypography.labelSm.copyWith(
              color: c.onSurfaceVariant,
            ),
          ),
          if (onRemove != null) ...[
            const SizedBox(width: 2),
            InkWell(
              onTap: onRemove,
              child: Icon(Icons.close, size: 15, color: c.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

/// Formats the context window for the top-bar chip, e.g. `8.2k/16k`.
///
/// Deliberately terse: it sits next to the project name on a phone, so it has
/// a few characters of room. An unknown budget renders as a bare count.
String formatContextWindow(int used, int budget) {
  String short(int v) {
    if (v >= 1000000) {
      final m = v / 1000000;
      return '${m >= 10 ? m.toStringAsFixed(0) : m.toStringAsFixed(1)}M';
    }
    if (v >= 1000) {
      final k = v / 1000;
      return '${k >= 10 ? k.toStringAsFixed(0) : k.toStringAsFixed(1)}k';
    }
    return '$v';
  }

  if (budget <= 0) return short(used);
  return '${short(used)}/${short(budget)}';
}

/// Offers to re-run work that an OS kill or crash interrupted.
///
/// The engine has always scanned the session journal for interrupted runs, but
/// nothing ever showed the result, so the journal was effectively write-only.
class _ResumeRunCard extends ConsumerWidget {
  const _ResumeRunCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final runs =
        ref.watch(engineControllerProvider).valueOrNull?.incompleteRuns ??
        const [];
    // Only the newest is offered: older ones are almost always stale, and a
    // stack of cards would bury the conversation.
    final run = runs.where((r) => r.canResume).firstOrNull;
    if (run == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: c.surfaceContainer,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
          border: Border.all(color: c.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.history_rounded, size: 18, color: c.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.t('chatResumeTitle'),
                    style: CadenceTypography.labelLg.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              l10n.t('chatResumeBody'),
              style: CadenceTypography.bodySm.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
              ),
              child: Text(
                run.prompt!.trim(),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: CadenceTypography.bodySm.copyWith(color: c.onSurface),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                FilledButton.icon(
                  onPressed: () => ref
                      .read(chatControllerProvider.notifier)
                      .resumeIncompleteRun(run),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(l10n.t('chatResumeAction')),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => ref
                      .read(engineControllerProvider.notifier)
                      .dismissIncompleteRun(run.sessionId),
                  child: Text(l10n.t('chatResumeDismiss')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows prompts waiting to send once the current run finishes.
class _QueuedPromptsBar extends ConsumerWidget {
  const _QueuedPromptsBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final queue = ref.watch(chatControllerProvider).queuedPrompts;
    if (queue.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.schedule_rounded, size: 15, color: c.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  l10n.t('chatQueuedCount').replaceAll(
                    '{n}',
                    '${queue.length}',
                  ),
                  style: CadenceTypography.labelSm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
              ),
              InkWell(
                onTap: () => ref
                    .read(chatControllerProvider.notifier)
                    .clearQueuedPrompts(),
                child: Text(
                  l10n.t('chatQueuedClear'),
                  style: CadenceTypography.labelSm.copyWith(color: c.accent),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final q in queue)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: c.surfaceContainer,
                  borderRadius: BorderRadius.circular(
                    CadenceSpacing.radiusSm,
                  ),
                  border: Border.all(color: c.outlineVariant),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        q.preview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: CadenceTypography.bodySm.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () => ref
                          .read(chatControllerProvider.notifier)
                          .cancelQueuedPrompt(q.id),
                      child: Icon(
                        Icons.close_rounded,
                        size: 15,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ChatBrowserPreviewCard extends ConsumerWidget {
  const _ChatBrowserPreviewCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final browser = ref.watch(browserControllerProvider);
    final hasActiveUrl =
        browser.currentUrl.isNotEmpty && browser.currentUrl != 'about:blank';
    final hasActivity =
        (browser.agentActivity ?? '').trim().isNotEmpty ||
        browser.agentIsDriving ||
        browser.isLoading;
    final snap = browser.lastSnapshot;
    if (!hasActiveUrl && !hasActivity && snap == null) {
      return const SizedBox.shrink();
    }

    final c = context.cadence;
    final title = (snap?['title'] as String?)?.trim();
    final elCount = (snap?['elements'] as List?)?.length ?? 0;
    final statusLabel = browser.isLoading
        ? 'Loading…'
        : (browser.agentIsDriving ? 'Active' : 'Ready');

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Material(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        child: InkWell(
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
          onTap: () => context.go('/browser'),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
              border: Border.all(
                color: browser.agentIsDriving ? c.accent : c.outlineVariant,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: c.primaryContainer,
                    borderRadius: BorderRadius.circular(
                      CadenceSpacing.radiusDefault,
                    ),
                    border: Border.all(color: c.primary),
                  ),
                  child: browser.isLoading
                      ? Padding(
                          padding: const EdgeInsets.all(8),
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: c.accent,
                          ),
                        )
                      : Icon(
                          Icons.language,
                          size: 18,
                          color: c.onPrimaryContainer,
                        ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: browser.agentIsDriving
                                  ? c.success
                                  : c.accent,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              (title != null && title.isNotEmpty)
                                  ? title
                                  : 'Browser Preview',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: CadenceTypography.labelSm.copyWith(
                                color: c.onSurface,
                              ),
                            ),
                          ),
                          Text(
                            statusLabel,
                            style: CadenceTypography.monoSm.copyWith(
                              color: browser.agentIsDriving
                                  ? c.success
                                  : c.onSurfaceVariant,
                              fontSize: 10.5,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hasActiveUrl
                            ? browser.currentUrl
                            : 'Tap to open live Browser tab',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: CadenceTypography.monoSm.copyWith(
                          color: c.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                      if ((browser.agentActivity ?? '').trim().isNotEmpty ||
                          elCount > 0) ...[
                        const SizedBox(height: 2),
                        Text(
                          (browser.agentActivity ?? '').trim().isNotEmpty
                              ? browser.agentActivity!.trim()
                              : '$elCount interactive DOM elements captured',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: CadenceTypography.bodySm.copyWith(
                            color: c.accent,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Open',
                      style: CadenceTypography.labelSm.copyWith(
                        color: c.accent,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(Icons.arrow_forward_ios, size: 12, color: c.accent),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
