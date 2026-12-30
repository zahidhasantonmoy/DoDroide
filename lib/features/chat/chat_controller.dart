import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_alert_center.dart';
import '../../core/security/secret_guard.dart';
import '../../core/security/secure_key_store.dart';
import '../../engine/agent_loop.dart';
import '../../engine/api_warmup_service.dart';
import '../../engine/agents_md_loader.dart';
import '../../engine/context_compactor.dart';
import '../../engine/engine_controller.dart';
import '../../engine/key_pool_store.dart';
import '../../engine/llm_router.dart';
import '../../engine/provider_ordering.dart';
import '../../engine/permission_evaluator.dart';
import '../../engine/repo_map.dart';
import '../../engine/rules_skills_loader.dart';
import '../../engine/session_journal.dart';
import '../../engine/tools/agent_tools.dart';
import '../../engine/tools/snapshot_manager.dart';
import '../browser/browser_controller.dart';
import '../browser/browser_engine.dart';
import '../github/github_controller.dart';
import '../plan/plan_controller.dart';
import '../plan/plan_models.dart';
import '../terminal/terminal_controller.dart';
import '../config/config_models.dart';
import '../config/config_repository.dart';
import '../ide/ide_controller.dart';
import '../projects/projects_controller.dart';
import '../storage/project_storage_resolver.dart';
import '../storage/storage_repository.dart';
import '../usage/usage_controller.dart';
import 'chat_models.dart';
import 'slash_command_registry.dart';

class ChatController extends Notifier<ChatState> {
  /// Rebuilt from router.json whenever a turn starts, so the budget follows
  /// the model's real context window instead of a fixed 16k.
  ContextCompactor _compactor = const ContextCompactor();
  LlmRouter? _router;
  AgentLoop? _activeLoop;
  Completer<bool>? _approvalCompleter;
  SnapshotManager? _snapshotManager;
  AgentsMdCache? _agentsMdCache;
  Timer? _agentsMdNoticeTimer;
  String? _pendingCommitMessage;
  int _msgSeq = 0;
  int _queueSeq = 0;
  bool _disposed = false;

  Future<List<SlashCommandEntry>> loadAvailableSkills() async {
    try {
      final storage = await ref.read(storageControllerProvider.future);
      final proj = ref
          .read(projectsControllerProvider)
          .valueOrNull
          ?.activeProject;
      final resolved = ProjectStorageResolver.resolve(
        repository: ref.read(storageRepositoryProvider),
        storage: storage,
        activeProject: proj,
      );
      return await RulesSkillsLoader(
        resolved.backend,
      ).loadSkills(projectRelativeRoot: resolved.relativeRoot);
    } catch (_) {
      return const [];
    }
  }

  @override
  ChatState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _agentsMdNoticeTimer?.cancel();
      _agentsMdNoticeTimer = null;
      _activeLoop?.cancel();
      final comp = _approvalCompleter;
      _approvalCompleter = null;
      if (comp != null && !comp.isCompleted) {
        comp.complete(false);
      }
      _router?.dispose();
      _router = null;
    });
    // Budget known up front so the context chip reads correctly before the
    // first message, not just after one has been appended.
    return ChatState(tokenBudget: _compactor.tokenBudget);
  }

  void setMode(AgentMode mode) {
    state = state.copyWith(mode: mode);
  }

  void setAutoApprove(bool enabled) {
    state = state.copyWith(autoApprove: enabled);
  }

  /// Clears the "AGENTS.md reloaded" chip after a few seconds.
  void _scheduleAgentsMdNoticeDismiss() {
    _agentsMdNoticeTimer?.cancel();
    _agentsMdNoticeTimer = Timer(const Duration(seconds: 6), () {
      if (_disposed) return;
      state = state.copyWith(clearAgentsMdNotice: true);
    });
  }

  void dismissAgentsMdNotice() {
    _agentsMdNoticeTimer?.cancel();
    state = state.copyWith(clearAgentsMdNotice: true);
  }

  void resolvePendingApproval(bool approved) {
    final comp = _approvalCompleter;
    _approvalCompleter = null;
    state = state.copyWith(clearApproval: true);
    if (comp != null && !comp.isCompleted) {
      comp.complete(approved);
    }
  }

  void stopRun() {
    _activeLoop?.cancel();
    resolvePendingApproval(false);
    // Stop means stop: draining the queue here would start the next prompt
    // immediately, which is the opposite of what the button promises.
    state = state.copyWith(isRunning: false, queuedPrompts: const []);
  }

  void clearSession() {
    stopRun();
    state = ChatState(
      mode: state.mode,
      sessionId: 'sess_${DateTime.now().millisecondsSinceEpoch}',
      tokenBudget: _compactor.tokenBudget,
    );
  }

  Future<void> addFileAttachment() async {
    try {
      final pick = await ref.read(safChannelProvider).pickAttachmentFile();
      if (pick == null || _disposed) return;
      await addRawAttachment(
        name: pick.name,
        mimeType: pick.mimeType,
        bytes: pick.bytes,
      );
    } catch (e) {
      if (_disposed) return;
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.storage,
            severity: ErrorSeverity.error,
            title: 'Attachment failed',
            message: e.toString(),
          );
    }
  }

  Future<void> addImageAttachment({bool fromCamera = false}) async {
    try {
      final saf = ref.read(safChannelProvider);
      final pick = fromCamera
          ? await saf.captureCameraPhoto()
          : await saf.pickImageFromGallery();
      if (pick == null || _disposed) return;
      await addRawAttachment(
        name: pick.name,
        mimeType: pick.mimeType,
        bytes: pick.bytes,
        forceImage: true,
      );
    } catch (e) {
      if (_disposed) return;
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.storage,
            severity: ErrorSeverity.error,
            title: fromCamera ? 'Camera capture failed' : 'Image pick failed',
            message: e.toString(),
          );
    }
  }

  Future<void> addRawAttachment({
    required String name,
    required String mimeType,
    required Uint8List bytes,
    bool forceImage = false,
  }) async {
    final isImage =
        forceImage ||
        mimeType.toLowerCase().startsWith('image/') ||
        RegExp(r'\.(png|jpe?g|webp|gif)$', caseSensitive: false).hasMatch(name);

    String? storedRel;
    try {
      final storage = await ref.read(storageControllerProvider.future);
      final backend = ref
          .read(storageRepositoryProvider)
          .activeBackendFor(storage);
      final proj = ref
          .read(projectsControllerProvider)
          .valueOrNull
          ?.activeProject;
      final prefix = (proj != null && !proj.isExternal) ? '${proj.path}/' : '';
      final safeName = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      storedRel =
          '$prefix.codingagent/context/attachments/'
          '${DateTime.now().millisecondsSinceEpoch}_$safeName';
      await backend.writeBytes(storedRel, bytes);
    } catch (_) {
      // Keep in memory even if project folder isn't initialized yet.
    }

    if (_disposed) return;
    String? extractedText;
    var truncated = false;
    if (!isImage && _looksTextual(name, mimeType)) {
      final prepared = ChatAttachment.prepareTextContent(name, bytes);
      extractedText = prepared.text;
      truncated = prepared.truncated;
    }

    final att = ChatAttachment(
      id: 'att_${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      mimeType: mimeType,
      isImage: isImage,
      sizeBytes: bytes.length,
      storedRelativePath: storedRel,
      bytes: bytes,
      extractedText: extractedText,
      wasTruncated: truncated,
    );
    state = state.copyWith(
      pendingAttachments: [...state.pendingAttachments, att],
    );
  }

  void removePendingAttachment(String id) {
    state = state.copyWith(
      pendingAttachments: state.pendingAttachments
          .where((a) => a.id != id)
          .toList(),
    );
  }

  bool _looksTextual(String name, String mime) {
    final m = mime.toLowerCase();
    if (m.startsWith('text/') ||
        m.contains('json') ||
        m.contains('xml') ||
        m.contains('javascript') ||
        m.contains('yaml') ||
        m.contains('csv')) {
      return true;
    }
    return RegExp(
      r'\.(txt|md|json|ya?ml|toml|xml|csv|log|dart|ts|tsx|js|jsx|py|kt|java|go|rs|c|cpp|h|css|html|sh|sql)$',
      caseSensitive: false,
    ).hasMatch(name);
  }

  Future<void> sendMessage(String rawInput) async {
    final input = rawInput.trim();
    final pending = List<ChatAttachment>.from(state.pendingAttachments);
    if (input.isEmpty && pending.isEmpty) return;

    // Typing while the agent works used to silently discard the message.
    // Queue it instead and send it once the current run ends.
    if (state.isRunning) {
      _enqueuePrompt(input, pending);
      return;
    }

    if (pending.isEmpty && input.startsWith('/')) {
      await _handleSlashCommand(input);
      return;
    }

    state = state.copyWith(pendingAttachments: const []);
    final text = input.isEmpty ? 'Analyze the attached file(s).' : input;
    _appendMessage(ChatMessageRole.user, text, attachments: pending);
    await _runAgentTurn();
  }

  Future<void> undoLast() async {
    final snap = _snapshotManager;
    if (snap == null || !snap.canUndo) {
      _appendMessage(
        ChatMessageRole.system,
        'Nothing to undo in this session.',
      );
      return;
    }
    final reverted = await snap.undoLast();
    state = state.copyWith(undoCount: snap.undoCount);
    _appendMessage(ChatMessageRole.system, 'Reverted changes to: $reverted');
  }

  Future<void> redoLast() async {
    final snap = _snapshotManager;
    if (snap == null || !snap.canRedo) {
      _appendMessage(ChatMessageRole.system, 'Nothing to redo.');
      return;
    }
    final reapplied = await snap.redoLast();
    state = state.copyWith(undoCount: snap.undoCount);
    _appendMessage(ChatMessageRole.system, 'Re-applied changes to: $reapplied');
  }

  Future<void> compactNow() async {
    final llmMessages = state.messages
        .where(
          (m) =>
              m.role == ChatMessageRole.user ||
              m.role == ChatMessageRole.assistant,
        )
        .map((m) => m.toLlmJson())
        .toList();
    final result = _compactor.compact(llmMessages);
    if (!result.didCompact) {
      _appendMessage(
        ChatMessageRole.system,
        'Conversation is already compact (${result.tokensBefore} est. tokens).',
      );
      return;
    }
    final rebuilt = <ChatMessage>[
      for (final m in result.messages)
        ChatMessage(
          id: _nextId(),
          role: m['role'] == 'user'
              ? ChatMessageRole.user
              : ChatMessageRole.assistant,
          text: m['content'].toString(),
          timestamp: DateTime.now(),
        ),
    ];
    final pct = (_compactor.usageRatio(result.messages) * 100).round();
    state = state.copyWith(
      messages: rebuilt,
      tokenUsagePct: pct,
      tokenUsed: _compactor.estimateTokens(result.messages),
      tokenBudget: _compactor.tokenBudget,
    );
    _appendMessage(
      ChatMessageRole.system,
      'Compacted ${result.compactedCount} message(s): ~${result.tokensBefore} → ~${result.tokensAfter} tokens.',
    );
  }

  /// `/init`: refreshes the project context summary and, additionally, asks the
  /// model to draft `AGENTS.md` from the repository.
  ///
  /// The summary write is unchanged from before AGENTS.md support, so projects
  /// that relied on `.codingagent/context/summary.md` keep working. The draft
  /// is only written when no AGENTS.md exists or the user approves replacing
  /// it; the starter stub that `StorageTreeInitializer` seeds counts as absent.
  Future<void> _runInit() async {
    final storage = await ref.read(storageControllerProvider.future);
    final proj = ref.read(projectsControllerProvider).valueOrNull?.activeProject;
    final resolved = ProjectStorageResolver.resolve(
      repository: ref.read(storageRepositoryProvider),
      storage: storage,
      activeProject: proj,
    );
    final backend = resolved.backend;
    final root = resolved.relativeRoot;
    final projectName = proj?.name ?? 'workspace';

    final summary = await RulesSkillsLoader(backend).generateProjectSummary(root);
    _appendMessage(
      ChatMessageRole.system,
      'Generated project context:\n$summary',
    );

    final agentsPath = root.isEmpty ? 'AGENTS.md' : '$root/AGENTS.md';
    final existing = await backend.exists(agentsPath)
        ? await backend.readText(agentsPath)
        : '';
    if (existing.trim().isNotEmpty && !_isStarterStub(existing)) {
      _approvalCompleter = Completer<bool>();
      state = state.copyWith(
        pendingApproval: ChatApprovalRequest(
          id: 'apr_init_${DateTime.now().millisecondsSinceEpoch}',
          toolName: 'write_file',
          summary:
              'Replace the existing $agentsPath with a freshly drafted one?\n'
              'The current file is ${existing.length} characters.',
        ),
      );
      final approved = await _approvalCompleter!.future;
      if (!approved || _disposed) {
        _appendMessage(
          ChatMessageRole.system,
          'Kept the existing AGENTS.md. The project context summary was still '
          'refreshed.',
        );
        return;
      }
    }

    final draft = await _draftAgentsMd(projectName: projectName, root: root);
    if (draft == null || _disposed) return;

    await backend.writeText(agentsPath, draft);
    _agentsMdCache?.invalidate();
    _appendMessage(
      ChatMessageRole.system,
      'Wrote $agentsPath — it applies from your next message.\n\n'
      '```markdown\n$draft\n```',
    );
  }

  /// A seeded starter file carries no project knowledge, so `/init` replaces it
  /// without asking.
  static bool _isStarterStub(String content) {
    return content.contains('— Agent Rules') &&
        content.contains('Follow existing project conventions.') &&
        content.length < 400;
  }

  /// Asks the model for an AGENTS.md draft, grounded in the repository map.
  Future<String?> _draftAgentsMd({
    required String projectName,
    required String root,
  }) async {
    final poolNotifier = ref.read(keyPoolControllerProvider.notifier);
    final providers = await poolNotifier.buildActiveLlmEndpoints();
    if (providers.isEmpty) {
      _appendMessage(
        ChatMessageRole.system,
        'No model is configured, so AGENTS.md was not drafted. Add a key in '
        'Settings → Models & keys, then run `/init` again.',
      );
      return null;
    }

    final storage = await ref.read(storageControllerProvider.future);
    final proj = ref.read(projectsControllerProvider).valueOrNull?.activeProject;
    final backend = ProjectStorageResolver.resolve(
      repository: ref.read(storageRepositoryProvider),
      storage: storage,
      activeProject: proj,
    ).backend;
    final repoMap = await RepoMapBuilder.build(
      backend,
      projectRelativeRoot: root,
    );

    final router = _router ??= LlmRouter();
    try {
      final response = await router.chatCompletion(
        providers: providers,
        enableStreaming: false,
        isCancelled: () => _disposed,
        messages: [
          {
            'role': 'system',
            'content':
                'You write AGENTS.md files following the agents.md open spec. '
                'Answer with Markdown only — no commentary, no code fence '
                'around the whole document.',
          },
          {
            'role': 'user',
            'content':
                'Write AGENTS.md for the project "$projectName" based on the '
                'repository map below. Use these level-2 sections exactly: '
                '"## Project Overview", "## Build & Test Commands", '
                '"## Code Style", "## Conventions". Infer the real build and '
                'test commands from the files you can see; where you cannot '
                'tell, say so plainly rather than inventing one. Keep it under '
                '60 lines.\n\n'
                'Repository map:\n```\n$repoMap\n```',
          },
        ],
      );

      final text = response.content.trim();
      if (text.isEmpty) {
        _appendMessage(
          ChatMessageRole.system,
          'The model returned an empty AGENTS.md draft — nothing was written. '
          'Run `/init` again to retry.',
        );
        return null;
      }
      return _stripOuterFence(text);
    } catch (e) {
      _appendMessage(
        ChatMessageRole.system,
        'Could not draft AGENTS.md ($e). The project context summary was still '
        'refreshed — run `/init` again to retry the draft.',
      );
      return null;
    }
  }

  /// Removes a ```markdown fence the model may have wrapped the whole file in.
  static String _stripOuterFence(String text) {
    final match = RegExp(
      r'^```[a-zA-Z]*\s*\n([\s\S]*?)\n```$',
    ).firstMatch(text.trim());
    return (match != null ? match.group(1)! : text).trim();
  }

  Future<void> _handleSlashCommand(String raw) async {
    final parts = raw.split(RegExp(r'\s+'));
    final cmd = parts.first.toLowerCase();
    final rest = raw.substring(cmd.length).trim();

    switch (cmd) {
      case '/undo':
        await undoLast();
      case '/redo':
        await redoLast();
      case '/compact':
        await compactNow();
      case '/clear':
        clearSession();
      case '/init':
        await _runInit();
      case '/learn':
        if (rest.isEmpty) {
          _appendMessage(
            ChatMessageRole.system,
            'Usage: /learn <note to remember>',
          );
          return;
        }
        final storage = await ref.read(storageControllerProvider.future);
        final backend = ref
            .read(storageRepositoryProvider)
            .activeBackendFor(storage);
        final proj = ref
            .read(projectsControllerProvider)
            .valueOrNull
            ?.activeProject;
        final root = proj != null && !proj.isExternal ? proj.path : '';
        await RulesSkillsLoader(backend).appendMemory(root, rest);
        _appendMessage(
          ChatMessageRole.system,
          'Saved to agent memory: "$rest"',
        );
      case '/pull':
        final ok = await ref.read(githubControllerProvider.notifier).pull();
        _appendMessage(
          ChatMessageRole.system,
          ok
              ? 'Pulled latest changes from GitHub.'
              : 'Pull failed — check GitHub connection in More → GitHub.',
        );
      case '/commit':
        final gh = ref.read(githubControllerProvider.notifier);
        await gh.refreshStatus();
        final msg = rest.isNotEmpty ? rest : await gh.generateCommitMessage();
        _pendingCommitMessage = msg;
        _appendMessage(
          ChatMessageRole.system,
          'Commit message ready:\n```\n$msg\n```\nRun `/push` to push (you will be asked to approve first).',
        );
      case '/push':
        final gh = ref.read(githubControllerProvider.notifier);
        final ghState = ref.read(githubControllerProvider);
        if (!ghState.isConnected || ghState.link == null) {
          _appendMessage(
            ChatMessageRole.system,
            'Connect a GitHub repository in More → GitHub first (or run `/connect`).',
          );
          return;
        }
        final msg = rest.isNotEmpty
            ? rest
            : (_pendingCommitMessage ?? ghState.commitMessage);
        final finalMsg = msg.trim().isNotEmpty
            ? msg.trim()
            : await gh.generateCommitMessage();
        final id = 'apr_push_${DateTime.now().millisecondsSinceEpoch}';
        _approvalCompleter = Completer<bool>();
        state = state.copyWith(
          pendingApproval: ChatApprovalRequest(
            id: id,
            toolName: 'git_push',
            summary:
                'Push commit to ${ghState.link!.fullName} (${ghState.link!.branch}):\n$finalMsg',
          ),
        );
        final approved = await _approvalCompleter!.future;
        if (!approved || _disposed) {
          _appendMessage(ChatMessageRole.system, 'Push cancelled.');
          return;
        }
        final sha = await gh.commitAndPush(overrideMessage: finalMsg);
        _pendingCommitMessage = null;
        _appendMessage(
          ChatMessageRole.system,
          sha != null
              ? 'Pushed commit ${sha.substring(0, 7)} to ${ghState.link!.fullName} (${ghState.link!.branch}).'
              : 'Push failed — see toast or More → GitHub for details.',
        );
      case '/connect':
        _appendMessage(
          ChatMessageRole.system,
          'Open **More → GitHub** to connect your token, or **Settings → Models & keys** for API keys.',
        );
      case '/browser':
        if (rest.isEmpty) {
          _appendMessage(
            ChatMessageRole.system,
            'Usage: /browser <task or URL> (or tap the Browser tab below).',
          );
          return;
        }
        _appendMessage(ChatMessageRole.user, rest);
        await _runAgentTurn();
      case '/plan':
        setMode(AgentMode.planning);
        if (rest.isEmpty) {
          _appendMessage(
            ChatMessageRole.system,
            'Switched to Plan mode (read-only). Describe what you want to build.',
          );
          return;
        }
        _appendMessage(ChatMessageRole.user, rest);
        await _runAgentTurn();
      default:
        // Check if it matches a loaded skill in app/skills or project/skills.
        final skills = await loadAvailableSkills();
        final match = skills
            .where((s) => s.name.toLowerCase() == cmd)
            .firstOrNull;
        if (match != null && match.promptTemplate != null) {
          final expanded = rest.isEmpty
              ? match.promptTemplate!
              : '${match.promptTemplate!}\n\nArguments: $rest';
          _appendMessage(ChatMessageRole.user, expanded);
          await _runAgentTurn();
          return;
        }
        _appendMessage(
          ChatMessageRole.system,
          'Unknown command: $cmd. Type `/` to browse commands and skills.',
        );
    }
  }

  Future<void> _runAgentTurn() async {
    state = state.copyWith(isRunning: true, rateLimitCooldownSec: 0);
    try {
      final storage = await ref.read(storageControllerProvider.future);
      final proj = ref
          .read(projectsControllerProvider)
          .valueOrNull
          ?.activeProject;
      final resolved = ProjectStorageResolver.resolve(
        repository: ref.read(storageRepositoryProvider),
        storage: storage,
        activeProject: proj,
      );
      final backend = resolved.backend;
      final projectRoot = resolved.relativeRoot;
      final projectName = proj?.name ?? 'workspace';

      final configBundle = await ref.read(configControllerProvider.future);
      final routerMap =
          configBundle.lastGoodMaps[ConfigFileKind.router] ??
          ConfigDefaults.routerConfig();
      final permsMap =
          configBundle.lastGoodMaps[ConfigFileKind.permissions] ??
          ConfigDefaults.permissionsConfig();
      final appMap =
          configBundle.lastGoodMaps[ConfigFileKind.config] ??
          ConfigDefaults.appConfig();
      // `guard` drives both halves of the secret protection: blockedPaths for
      // the file tools below, redactSecretsInChat for the history we send up.
      final guard = SecretGuard.fromConfig(
        (appMap['guard'] as Map?)?.cast<String, dynamic>(),
      );
      _compactor = ContextCompactor.forContextWindow(
        (routerMap['contextWindowTokens'] as num?)?.toInt(),
      );
      if (state.tokenBudget != _compactor.tokenBudget) {
        state = state.copyWith(tokenBudget: _compactor.tokenBudget);
      }

      final keyStore = ref.read(secureKeyStoreProvider);
      final keyRef = routerMap['unifiedKeyRef'] as String?;
      final apiKey = await keyStore.resolveReferenceOrNull(keyRef);
      final baseUrl =
          (routerMap['baseUrl'] as String?) ?? 'https://api.openai.com/v1';
      final rawProviders = (routerMap['providers'] as List?) ?? const [];
      final limits = (routerMap['limits'] as Map?) ?? const {};
      final cooldownSec = (limits['cooldownOnRateLimitSec'] as int?) ?? 60;
      // Until these were read the router kept its own defaults, so a config
      // of 3 retries with [2,5,15] backoff actually ran 1 retry at [1,2].
      final configuredRetries = (limits['maxRetries'] as int?) ?? 3;
      final rawBackoff =
          (appMap['router'] as Map?)?['retryBackoffSec'] as List?;
      final backoff = rawBackoff
          ?.whereType<num>()
          .map((n) => n.toInt())
          .where((n) => n > 0)
          .toList();

      final poolNotifier = ref.read(keyPoolControllerProvider.notifier);
      final pooledProviders = await poolNotifier.buildActiveLlmEndpoints();
      final searchEndpoints = await poolNotifier.buildActiveSearchEndpoints();

      final configuredProviders = pooledProviders.isNotEmpty
          ? pooledProviders
          : <ProviderEndpoint>[
              if (rawProviders.isEmpty)
                ProviderEndpoint(
                  name: 'default',
                  baseUrl: baseUrl,
                  model: 'auto',
                  apiKey: apiKey,
                )
              else
                for (final p in rawProviders)
                  ProviderEndpoint(
                    name: ((p as Map)['name'] as String?) ?? 'provider',
                    baseUrl: (p['baseUrl'] as String?) ?? baseUrl,
                    model: (p['model'] as String?) ?? 'auto',
                    apiKey: apiKey,
                  ),
            ];

      // router.fallbackOrder, previously validated and saved but never used:
      // providers were tried in declaration order whatever it said. Names it
      // does not mention keep their order, after the ones it does.
      final baseProviders = applyPlanningModel(
        applyFallbackOrder(
          configuredProviders,
          (routerMap['fallbackOrder'] as List?)?.whereType<String>().toList(),
        ),
        state.mode,
        routerMap['planningModel'] as String?,
      );
      // Prioritize verified-healthy endpoints from the one-time startup API
      // warmup check (and demote known-dead keys) so chat starts fast.
      final providers = ref
          .read(apiWarmupControllerProvider.notifier)
          .rankForMode(baseProviders, state.mode);

      final snap = _snapshotManager ??= SnapshotManager(
        backend,
        projectRelativeRoot: projectRoot,
      );
      final pty = ref.read(ptyChannelProvider);
      // Shared engine-scoped registry: built-ins plus anything else mounted
      // into the capability surface for this engine session.
      final tools = AgentTools(
        registry: ref.read(toolRegistryProvider),
        backend: backend,
        projectRelativeRoot: projectRoot,
        snapshots: snap,
        guard: guard,
        searchEndpoints: searchEndpoints,
        browserDriver: ref.read(browserEngineProvider),
        browserActivityHook: (activity) {
          // Drives the Browser tab's live banner and highlight.
          final notifier = ref.read(browserControllerProvider.notifier);
          if (activity == null) {
            notifier.clearAgentActivity();
          } else {
            notifier.setAgentActivity(activity);
          }
        },
        browserOpenHook: (url) async {
          ref.read(browserControllerProvider.notifier).openUrl(url);
        },
        commandHook: (cmd) async {
          final res = await pty.runOneShot(
            command: cmd,
            cwd: storage.fastModeRootPath,
          );
          final suffix = res.timedOut
              ? '\n[timed out]'
              : '\n[exit ${res.exitCode}]';
          return '${res.output}$suffix';
        },
      );
      final router = _router ??= LlmRouter(
        cooldownOnRateLimitSec: cooldownSec,
        maxRetries: configuredRetries < 0 ? 0 : configuredRetries,
        retryBackoffSec: (backoff == null || backoff.isEmpty)
            ? const [2, 5, 15]
            : backoff,
      );
      // The file open in the editor selects which nested AGENTS.md apply.
      final activeFilePath = ref
          .read(ideControllerProvider)
          .valueOrNull
          ?.activeTabPath;
      final agentsCache = _agentsMdCache ??= AgentsMdCache(
        AgentsMdLoader(backend),
      );
      final loop = AgentLoop(
        router: router,
        tools: tools,
        // Same budget the UI reports; the loop used to build its own 16k one.
        compactor: _compactor,
        permissions: PermissionEvaluator.fromConfig(permsMap),
        rulesLoader: RulesSkillsLoader(backend),
        journal: SessionJournal(backend),
        projectRelativeRoot: projectRoot,
        projectName: projectName,
        activeFilePath: activeFilePath,
        agentsMdCache: agentsCache,
        onUsage: (report) {
          // Fire-and-forget: usage accounting must never delay or fail a turn.
          ref.read(usageControllerProvider.notifier).record(
                provider: report.provider,
                model: report.model,
                promptTokens: report.promptTokens,
                completionTokens: report.completionTokens,
              );
        },
      );
      _activeLoop = loop;

      final llmHistory = state.messages
          .where(
            (m) =>
                m.role == ChatMessageRole.user ||
                m.role == ChatMessageRole.assistant,
          )
          .map((m) => m.toLlmJson())
          .map((json) {
            // Pasted keys are the common case here: the user drops a snippet
            // into chat, and without this it goes straight to the provider.
            final content = json['content'];
            if (content is! String) return json;
            final clean = guard.redact(content);
            return clean == content
                ? json
                : <String, dynamic>{...json, 'content': clean};
          })
          .toList();

      String? streamingMsgId;
      String? activeToolCardId;
      await loop.run(
        sessionId: state.sessionId,
        mode: state.mode,
        providers: providers,
        conversation: llmHistory,
        requestApproval: (toolName, args, summary) async {
          if (state.autoApprove) {
            return true;
          }
          final id = 'apr_${DateTime.now().millisecondsSinceEpoch}';
          _approvalCompleter = Completer<bool>();
          state = state.copyWith(
            pendingApproval: ChatApprovalRequest(
              id: id,
              toolName: toolName,
              summary: summary,
            ),
          );
          // Honours background.notifyOnApproval; the in-app approval card
          // still appears either way, so muting this cannot strand a turn.
          if (ref.read(notificationPrefsProvider).notifyOnApproval) {
            await ref
                .read(backgroundChannelProvider)
                .showApprovalNotification(
                  approvalId: id,
                  title: 'Approval required: $toolName',
                  detail: summary,
                );
          }
          return _approvalCompleter!.future;
        },
        onEvent: (ev) {
          if (_disposed) return;
          switch (ev.type) {
            case 'provider_active':
              state = state.copyWith(
                activeProviderLabel: ev.text,
                clearWaiting: true,
                clearSwitching: true,
              );
            case 'provider_switching':
              state = state.copyWith(switchingStatus: ev.text);
              if (ev.providerName != null) {
                ref
                    .read(keyPoolControllerProvider.notifier)
                    .markStatus(
                      ev.providerName!,
                      ev.text.contains('401') || ev.text.contains('403')
                          ? KeyHealthStatus.authError
                          : KeyHealthStatus.cooldown,
                      cooldownUntil: DateTime.now().add(
                        Duration(seconds: cooldownSec),
                      ),
                      lastError: ev.text,
                    );
              }
            case 'waiting_cooldown':
              state = state.copyWith(waitingCooldownText: ev.text);
            case 'agents_md_reloaded':
              final sources =
                  (ev.toolArgs?['sources'] as List?)?.length ?? 0;
              state = state.copyWith(
                agentsMdNotice: sources == 0
                    ? 'AGENTS.md removed — instructions cleared'
                    : 'AGENTS.md reloaded · $sources file(s)'
                          '${ev.toolArgs?['truncated'] == true ? ' · truncated at 12 KB' : ''}',
              );
              _scheduleAgentsMdNoticeDismiss();
            case 'assistant_delta':
              if (streamingMsgId == null) {
                streamingMsgId = _nextId();
                _appendMessageWithId(
                  streamingMsgId!,
                  ChatMessageRole.assistant,
                  ev.text,
                );
              } else {
                _appendToMessage(streamingMsgId!, ev.text);
              }
            case 'assistant':
              activeToolCardId = null;
              if (streamingMsgId != null) {
                _replaceMessageText(streamingMsgId!, ev.text);
                streamingMsgId = null;
              } else {
                _appendMessage(ChatMessageRole.assistant, ev.text);
              }
              if (state.mode == AgentMode.planning) {
                final parsedPlan = PlanArtifact.parseFromAssistantText(ev.text);
                if (parsedPlan != null) {
                  unawaited(
                    ref
                        .read(planControllerProvider.notifier)
                        .setPlan(parsedPlan),
                  );
                }
              }
            case 'tool_call':
              streamingMsgId = null;
              final toolName = ev.toolName ?? 'tool';
              final stepLabel = _describeToolStep(toolName, ev.toolArgs);
              final isBrowserTool = toolName.startsWith('browser_');
              if (isBrowserTool && activeToolCardId != null) {
                final existing = state.messages
                    .where((m) => m.id == activeToolCardId)
                    .firstOrNull;
                if (existing != null && existing.toolName == 'browser_agent') {
                  final updatedSteps = [
                    ...existing.toolSteps,
                    ChatToolStep(label: stepLabel, toolName: toolName),
                  ];
                  _replaceToolCard(
                    activeToolCardId!,
                    steps: updatedSteps,
                    isInProgress: true,
                    actionUrl:
                        (ev.toolArgs?['url'] as String?) ?? existing.actionUrl,
                  );
                  break;
                }
              }
              activeToolCardId = _nextId();
              _appendMessageWithId(
                activeToolCardId!,
                ChatMessageRole.tool,
                stepLabel,
                toolName: isBrowserTool ? 'browser_agent' : toolName,
                actionUrl: isBrowserTool
                    ? ((ev.toolArgs?['url'] as String?) ??
                          ref.read(browserControllerProvider).currentUrl)
                    : null,
                toolSteps: [ChatToolStep(label: stepLabel, toolName: toolName)],
                isInProgress: true,
              );
            case 'tool_result':
              streamingMsgId = null;
              final isBrowserTool =
                  ev.toolName != null && ev.toolName!.startsWith('browser_');
              if (isBrowserTool && activeToolCardId != null) {
                final existing = state.messages
                    .where((m) => m.id == activeToolCardId)
                    .firstOrNull;
                if (existing != null && existing.toolName == 'browser_agent') {
                  final updatedSteps = [
                    for (var i = 0; i < existing.toolSteps.length; i++)
                      if (i == existing.toolSteps.length - 1)
                        ChatToolStep(
                          label: existing.toolSteps[i].label,
                          toolName: existing.toolSteps[i].toolName,
                          isDone: true,
                          isError: ev.text.startsWith('Error:'),
                        )
                      else
                        existing.toolSteps[i],
                  ];
                  final currentUrl = ref
                      .read(browserControllerProvider)
                      .currentUrl;
                  _replaceToolCard(
                    activeToolCardId!,
                    text: ev.text,
                    steps: updatedSteps,
                    isInProgress: false,
                    actionUrl: currentUrl.isNotEmpty
                        ? currentUrl
                        : (ev.toolArgs?['url'] as String?) ??
                              existing.actionUrl,
                  );
                  break;
                }
              }
              final actionUrl = isBrowserTool
                  ? ((ev.toolArgs?['url'] as String?) ??
                        ref.read(browserControllerProvider).currentUrl)
                  : null;
              if (activeToolCardId != null) {
                _replaceToolCard(
                  activeToolCardId!,
                  text: ev.text,
                  steps: [
                    ChatToolStep(
                      label: _describeToolStep(
                        ev.toolName ?? 'tool',
                        ev.toolArgs,
                      ),
                      toolName: ev.toolName ?? 'tool',
                      isDone: true,
                      isError: ev.text.startsWith('Error:'),
                    ),
                  ],
                  isInProgress: false,
                  actionUrl: actionUrl,
                );
                activeToolCardId = null;
              } else {
                _appendMessage(
                  ChatMessageRole.tool,
                  ev.text,
                  toolName: ev.toolName,
                  actionUrl: actionUrl,
                );
              }
              if (ev.toolName == 'write_file' || ev.toolName == 'edit_file') {
                RepoMapBuilder.invalidate(projectRoot);
                final changedPath = ev.toolArgs?['path'] as String?;
                if (changedPath != null && changedPath.isNotEmpty) {
                  unawaited(
                    ref
                        .read(ideControllerProvider.notifier)
                        .onExternalFileChanged(changedPath),
                  );
                }
              }
              state = state.copyWith(undoCount: snap.undoCount);
            case 'tool_denied':
              streamingMsgId = null;
              activeToolCardId = null;
              _appendMessage(
                ChatMessageRole.tool,
                ev.text,
                toolName: ev.toolName,
                isDenied: true,
              );
            case 'rate_limit':
              state = state.copyWith(switchingStatus: ev.text);
            case 'system':
              _appendMessage(ChatMessageRole.system, ev.text);
          }
        },
      );
    } on RateLimitExhaustedException catch (rl) {
      if (_disposed) return;
      state = state.copyWith(
        rateLimitCooldownSec: rl.retryAfterSeconds,
        clearWaiting: true,
      );
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.network,
            severity: ErrorSeverity.warning,
            title: 'All API keys rate limited',
            message: rl.toString(),
            code: 'HTTP_429',
          );
      _appendMessage(ChatMessageRole.system, rl.toString());
    } catch (e, st) {
      if (_disposed) return;
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.network,
            severity: ErrorSeverity.error,
            title: 'Agent run failed',
            message: e.toString(),
            technicalDetails: st.toString(),
          );
      _appendMessage(ChatMessageRole.system, 'Error: $e');
    } finally {
      _activeLoop = null;
      if (!_disposed) {
        state = state.copyWith(
          isRunning: false,
          clearApproval: true,
          clearWaiting: true,
          clearSwitching: true,
        );
        // background.notifyOnDone: the point of the setting is a long run that
        // finishes while the app is in the background, so the notification is
        // posted here rather than only on the foreground path.
        await _notifyRunFinished();
        await _autoPushIfEnabled();
        // Anything typed during the run goes now. Scheduled rather than
        // awaited so this run's frame finishes settling first.
        unawaited(Future.microtask(_drainQueue));
      }
    }
  }

  /// Commits and pushes when `sync.autoPushOnFinish` is on.
  ///
  /// Opt-in and off by default: pushing without being asked is not something
  /// to do behind the user's back. No-ops when GitHub is not connected, since
  /// [GithubController.commitAndPush] requires a token and a linked repo.
  Future<void> _autoPushIfEnabled() async {
    try {
      if (!ref.read(syncPrefsProvider).autoPushOnFinish) return;
      final github = ref.read(githubControllerProvider.notifier);
      final generated = await github.generateCommitMessage();
      final message = generated.trim().isEmpty
          ? 'DoDroide: agent run on ${ref.read(syncPrefsProvider).deviceName}'
          : generated.trim();
      await github.commitAndPush(overrideMessage: message);
    } catch (_) {
      // A sync failure must not surface as a failed agent turn; the GitHub
      // screen already reports its own last message.
    }
  }

  /// Posts the "agent finished" notification when `background.notifyOnDone`
  /// is on. Never throws: a failed notification must not fail the turn.
  Future<void> _notifyRunFinished() async {
    try {
      if (!ref.read(notificationPrefsProvider).notifyOnDone) return;
      await ref
          .read(backgroundChannelProvider)
          .showNotification(
            channel: 'dodroide_schedules',
            title: 'Agent finished',
            body: state.messages.isEmpty
                ? 'Run complete.'
                : 'Run complete · ${state.messages.length} messages',
          );
    } catch (_) {}
  }

  void _appendMessage(
    ChatMessageRole role,
    String text, {
    String? toolName,
    bool isDenied = false,
    String? actionUrl,
    List<ChatAttachment> attachments = const [],
  }) {
    _appendMessageWithId(
      _nextId(),
      role,
      text,
      toolName: toolName,
      isDenied: isDenied,
      actionUrl: actionUrl,
      attachments: attachments,
    );
  }

  void _appendMessageWithId(
    String id,
    ChatMessageRole role,
    String text, {
    String? toolName,
    bool isDenied = false,
    String? actionUrl,
    List<ChatAttachment> attachments = const [],
    List<ChatToolStep> toolSteps = const [],
    bool isInProgress = false,
  }) {
    final msg = ChatMessage(
      id: id,
      role: role,
      text: text,
      timestamp: DateTime.now(),
      toolName: toolName,
      isDenied: isDenied,
      actionUrl: actionUrl,
      attachments: attachments,
      toolSteps: toolSteps,
      isInProgress: isInProgress,
    );
    final updated = [...state.messages, msg];
    final llm = updated.map((m) => m.toLlmJson()).toList();
    final pct = (_compactor.usageRatio(llm) * 100).round();
    state = state.copyWith(
      messages: updated,
      tokenUsagePct: pct,
      tokenUsed: _compactor.estimateTokens(llm),
      tokenBudget: _compactor.tokenBudget,
    );
  }

  String _describeToolStep(String toolName, Map<String, dynamic>? args) {
    return switch (toolName) {
      'browser_open' => 'Opening ${args?['url'] ?? 'page'}…',
      'browser_snapshot' => 'Reading page snapshot…',
      'browser_type' => 'Typing "${args?['text'] ?? ''}"…',
      'browser_click' =>
        'Clicking ${args?['text'] ?? (args?['ref'] != null ? 'result #${args!['ref']}' : (args?['selector'] ?? 'element'))}…',
      'browser_press_key' => 'Pressing ${args?['key'] ?? 'Enter'}…',
      'browser_scroll' => 'Scrolling ${args?['direction'] ?? 'down'}…',
      'browser_extract' => 'Extracting ${args?['query'] ?? 'results'}…',
      'write_file' => 'Writing ${args?['path'] ?? 'file'}…',
      'edit_file' => 'Editing ${args?['path'] ?? 'file'}…',
      'read_file' => 'Reading ${args?['path'] ?? 'file'}…',
      'run_command' => 'Running command…',
      _ => 'Running $toolName…',
    };
  }

  void _replaceToolCard(
    String id, {
    String? text,
    List<ChatToolStep>? steps,
    bool? isInProgress,
    String? actionUrl,
  }) {
    final updated = [
      for (final m in state.messages)
        if (m.id == id)
          ChatMessage(
            id: m.id,
            role: m.role,
            text: text ?? m.text,
            timestamp: m.timestamp,
            toolName: m.toolName,
            isDenied: m.isDenied,
            actionUrl: actionUrl ?? m.actionUrl,
            attachments: m.attachments,
            toolSteps: steps ?? m.toolSteps,
            isInProgress: isInProgress ?? m.isInProgress,
          )
        else
          m,
    ];
    state = state.copyWith(messages: updated);
  }

  void _appendToMessage(String id, String delta) {
    final updated = [
      for (final m in state.messages)
        if (m.id == id)
          ChatMessage(
            id: m.id,
            role: m.role,
            text: '${m.text}$delta',
            timestamp: m.timestamp,
            toolName: m.toolName,
            isDenied: m.isDenied,
          )
        else
          m,
    ];
    state = state.copyWith(messages: updated);
  }

  void _replaceMessageText(String id, String text) {
    final updated = [
      for (final m in state.messages)
        if (m.id == id)
          ChatMessage(
            id: m.id,
            role: m.role,
            text: text,
            timestamp: m.timestamp,
            toolName: m.toolName,
            isDenied: m.isDenied,
          )
        else
          m,
    ];
    state = state.copyWith(messages: updated);
  }

  // ---- Queued prompts -----------------------------------------------------

  /// Adds a prompt to the queue and clears the composer's attachments, so the
  /// next message starts clean just as it would after a normal send.
  void _enqueuePrompt(String text, List<ChatAttachment> attachments) {
    state = state.copyWith(
      queuedPrompts: [
        ...state.queuedPrompts,
        QueuedPrompt(
          id: 'q_${++_queueSeq}',
          text: text,
          attachments: attachments,
        ),
      ],
      pendingAttachments: const [],
    );
  }

  /// Removes one queued prompt before it runs.
  void cancelQueuedPrompt(String id) {
    state = state.copyWith(
      queuedPrompts: state.queuedPrompts.where((q) => q.id != id).toList(),
    );
  }

  /// Drops every queued prompt.
  void clearQueuedPrompts() {
    if (state.queuedPrompts.isEmpty) return;
    state = state.copyWith(queuedPrompts: const []);
  }

  /// Sends the next queued prompt, if the agent is free.
  ///
  /// Called after a run settles. Each queued prompt is sent as a normal
  /// message, so one that is itself interrupted leaves the rest queued.
  Future<void> _drainQueue() async {
    if (_disposed || state.isRunning) return;
    final queue = state.queuedPrompts;
    if (queue.isEmpty) return;

    final next = queue.first;
    state = state.copyWith(
      queuedPrompts: queue.skip(1).toList(),
      pendingAttachments: next.attachments,
    );
    await sendMessage(next.text);
  }

  // ---- Resume -------------------------------------------------------------

  /// Re-runs an interrupted session's original prompt.
  ///
  /// The journal records the prompt but not the conversation, so this restarts
  /// the work rather than continuing mid-step. The run is closed out first so
  /// it cannot be offered again after a successful resume.
  Future<void> resumeIncompleteRun(IncompleteRunSummary run) async {
    if (!run.canResume || state.isRunning) return;
    await ref
        .read(engineControllerProvider.notifier)
        .dismissIncompleteRun(run.sessionId);
    if (_disposed) return;
    await sendMessage(run.prompt!);
  }

  String _nextId() => 'm_${++_msgSeq}';

}

final chatControllerProvider = NotifierProvider<ChatController, ChatState>(
  ChatController.new,
);
