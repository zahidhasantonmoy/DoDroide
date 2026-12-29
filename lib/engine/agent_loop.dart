import 'dart:async';
import 'agent_mode.dart';
import 'agents_md_loader.dart';
import 'context_compactor.dart';
import 'mcp/mcp_tool_provider.dart';
import 'llm_router.dart';
import 'permission_evaluator.dart';
import 'repo_map.dart';
import 'rules_skills_loader.dart';
import 'session_journal.dart';
import 'tool_call_parser.dart';
import 'tools/agent_tools.dart';
import 'tools/builtin_tools.dart';
import 'tools/tool_registry.dart';

export 'agent_mode.dart';

typedef ApprovalRequester =
    Future<bool> Function(
      String toolName,
      Map<String, dynamic> args,
      String summary,
    );

typedef AgentStepCallback = void Function(AgentLoopEvent event);

class AgentLoopEvent {
  const AgentLoopEvent({
    required this.type,
    required this.text,
    this.toolName,
    this.toolArgs,
    this.toolOutput,
    this.approved,
    this.providerName,
    this.model,
  });

  /// assistant | assistant_delta | tool_call | tool_result | tool_denied | system | rate_limit | provider_active | waiting_cooldown
  final String type;
  final String text;
  final String? toolName;
  final Map<String, dynamic>? toolArgs;
  final String? toolOutput;
  final bool? approved;
  final String? providerName;
  final String? model;
}

/// Tokens consumed by one model response, handed to the usage tracker.
class UsageReport {
  const UsageReport({
    required this.provider,
    required this.model,
    required this.promptTokens,
    required this.completionTokens,
  });

  final String provider;
  final String model;
  final int promptTokens;
  final int completionTokens;

  int get totalTokens => promptTokens + completionTokens;
}

/// Receives one [UsageReport] per completion.
typedef UsageSink = void Function(UsageReport report);

/// Pro Coding Agent Loop:
/// - 25-step budget with automatic mid-run context compaction
/// - Compact Repo Map + Pro engineering system prompt
/// - Real-time SSE streaming deltas
/// - Dual tool-call parsing (native OpenAI + XML/JSON fallback)
/// - Stuck-loop detector with Tier-1 stronger-model escalation
/// - Auto-verify self-correction nudge after file mutations
class AgentLoop {
  AgentLoop({
    required this.router,
    required this.tools,
    required this.permissions,
    required this.rulesLoader,
    this.journal,
    this.compactor = const ContextCompactor(),
    this.projectRelativeRoot = '',
    this.projectName = 'project',
    this.maxSteps = 25,
    this.inlineOutputLimit = 4096,
    this.enableStreaming = true,
    this.activeFilePath,
    this.agentsMdCache,
    this.onUsage,
  });

  final LlmRouter router;
  final AgentTools tools;
  final PermissionEvaluator permissions;
  final RulesSkillsLoader rulesLoader;
  final SessionJournal? journal;
  final ContextCompactor compactor;
  final String projectRelativeRoot;
  final String projectName;

  /// Project-relative path of the file open in the editor, which decides which
  /// nested `AGENTS.md` files apply.
  final String? activeFilePath;

  /// Session-scoped cache of the merged AGENTS.md block.
  final AgentsMdCache? agentsMdCache;

  /// Optional sink for per-completion token counts. Null in tests and in any
  /// caller that does not track usage.
  final UsageSink? onUsage;
  final int maxSteps;
  final int inlineOutputLimit;
  final bool enableStreaming;

  bool _cancelled = false;

  /// Historical built-in mode surfaces, kept as the reference that the
  /// registry's derived surfaces are asserted against in
  /// `test/w1_tool_registry_test.dart`.
  static const Set<String> planReadOnlyTools = {
    'read_file',
    'list_dir',
    'search_files',
    'web_search',
    'web_fetch',
    'browser_open',
    'browser_snapshot',
    'browser_scroll',
    'browser_extract',
  };

  static const Set<String> askAllowedTools = {'web_fetch'};

  /// Built-ins only, backing the static gate used by callers that have no run
  /// in flight. A live run gates through its own `tools.registry`, so MCP and
  /// skill-scoped tools are covered too.
  static final ToolRegistry _builtinRegistry = ToolRegistry()
    ..registerAll(BuiltinTools.providers(), protected: true);

  static bool isToolAllowedInMode(AgentMode mode, String toolName) {
    return _builtinRegistry.isAllowedInMode(mode, toolName);
  }

  static String modeBlockedMessage(AgentMode mode, String toolName) {
    return switch (mode) {
      AgentMode.planning => 'Plan mode: read-only ($toolName blocked).',
      AgentMode.ask =>
        'Ask mode: tools disabled except web_fetch ($toolName blocked).',
      AgentMode.fast || AgentMode.goal => 'Blocked: $toolName',
    };
  }

  void cancel() {
    _cancelled = true;
  }

  Future<void> run({
    required String sessionId,
    required AgentMode mode,
    required List<ProviderEndpoint> providers,
    required List<Map<String, dynamic>> conversation,
    required ApprovalRequester requestApproval,
    required AgentStepCallback onEvent,
  }) async {
    _cancelled = false;
    final systemContext = await rulesLoader.buildSystemContext(
      projectRelativeRoot: projectRelativeRoot,
      activeFilePath: activeFilePath,
      agentsCache: agentsMdCache,
    );
    final baseContext = systemContext.text;
    if (systemContext.agentsMdReloaded) {
      onEvent(
        AgentLoopEvent(
          type: 'agents_md_reloaded',
          text: 'AGENTS.md reloaded',
          toolArgs: {
            'sources': systemContext.agentsMd.sources
                .map((s) => s.path)
                .toList(),
            'truncated': systemContext.agentsMd.wasTruncated,
          },
        ),
      );
    }
    final repoMap = await RepoMapBuilder.build(
      tools.backend,
      projectRelativeRoot: projectRelativeRoot,
    );

    final modeHint = switch (mode) {
      AgentMode.planning =>
        '''
Mode: PLAN (READ-ONLY).
- You may ONLY read files, search, and inspect read-only web/browser snapshots.
- Mutating tools (write_file, edit_file, run_command, browser_click, browser_type, browser_press_key) are strictly blocked by the tool gate.
- Output a structured plan artifact divided into numbered phases using a fenced ```dodroide-plan JSON block:
```dodroide-plan
{"title":"Feature title","phases":[{"id":"phase-1","title":"Phase title","tasks":[{"id":"t1","title":"Concrete task"}],"verification":"Command or check to verify"}]}
```
''',
      AgentMode.ask =>
        '''
Mode: ASK (NO PROJECT TOOLS).
- Answer questions about the project using conversation context and the Repository Map below.
- Only `web_fetch` is available; do NOT attempt to read/write files or run commands.
- Never claim the project is empty if files appear in the Repository Map below; if exact file contents are unavailable, state clearly that you can see the file exists in the map but cannot read its contents in Ask mode.
''',
      AgentMode.fast =>
        '\nMode: FAST. Inspect before editing, apply minimal surgical patches, and verify your changes.',
      AgentMode.goal =>
        '\nMode: GOAL WORKER (AUTOPILOT). Execute only your assigned task and acceptance criteria. Read the goal journal first, make minimal surgical edits, run the verify command, and append <=3 bullet lines to the journal at completion.',
    };

    final repoSection = repoMap.isNotEmpty
        ? '\n\n## Repository Map\n```\n$repoMap\n```'
        : '';

    const harnessDiscipline = '''

## Engineering & Browser Automation Discipline
- Always call `read_file` to inspect exact lines before calling `edit_file`.
- Prefer surgical `edit_file` patches over rewriting entire files.
- After editing code, verify your changes if a check command is available.
- For browser tasks: ALWAYS complete all requested steps end-to-end using `browser_open` → `browser_type` (with `submit: true`) → `browser_click` → `browser_extract` without asking "should I continue?".
- Ground-truth rule: every statement about a webpage must come strictly from the latest `browser_*` tool output. Never narrate unperformed steps.
- If a browser step fails, retry up to 3 times using a different approach (alternate `ref`, CSS selector, `browser_press_key("Enter")`, or direct URL) before pausing for the user.
- Only pause to ask the user when a snapshot reports a BLOCKER (login/OTP, CAPTCHA, or payment) or a tool is denied by permissions.
- If a tool returns an error, diagnose the exact message and try a corrected call.
- If native tool calling is unavailable, emit `<tool_call>{"name":"tool_name","arguments":{...}}</tool_call>`.
''';

    var messages = <Map<String, dynamic>>[
      {
        'role': 'system',
        'content': '$baseContext$modeHint$harnessDiscipline$repoSection',
      },
      ...conversation,
    ];

    // Registry-derived, memoized per mode — no per-send schema rebuild.
    final toolSchemas = tools.registry.schemasFor(mode);

    // The originating prompt rides along, so an interrupted run can actually
    // be resumed. Without it the journal recorded that work was lost but not
    // what the work was.
    // Redacted first: the journal lands in the project tree, which on the
    // default shared-storage root any app can read. Tool output and chat
    // history already go through the guard; this path must too.
    final rawPrompt = conversation.lastWhere(
      (m) => m['role'] == 'user',
      orElse: () => const <String, dynamic>{},
    )['content'];
    final lastUserPrompt = rawPrompt is String
        ? tools.context.guard.redact(rawPrompt)
        : null;

    await _logJournal(
      sessionId,
      JournalEventType.runStarted,
      0,
      'Pro agent run started (${mode.name})',
      payload: {
        'mode': mode.name,
        if (lastUserPrompt != null && lastUserPrompt.isNotEmpty)
          'prompt': lastUserPrompt,
      },
    );

    var activeProviders = List<ProviderEndpoint>.from(providers);
    var mutatedCodeFiles = false;
    var verifyPrompted = false;
    var emptyRetries = 0;
    String? lastFailureSig;
    var repeatFailureCount = 0;
    const codeExts = {
      'dart',
      'ts',
      'tsx',
      'js',
      'jsx',
      'py',
      'kt',
      'java',
      'go',
      'rs',
      'c',
      'cpp',
      'h',
    };

    for (var step = 1; step <= maxSteps; step++) {
      if (_cancelled) {
        await _logJournal(
          sessionId,
          JournalEventType.runCancelled,
          step,
          'Cancelled by user',
        );
        onEvent(const AgentLoopEvent(type: 'system', text: 'Run stopped.'));
        return;
      }

      // Automatic mid-run context compaction if above 75% token budget
      if (compactor.usageRatio(messages) >= 0.75) {
        final compacted = compactor.compact(messages);
        if (compacted.didCompact) {
          messages = compacted.messages;
          onEvent(
            AgentLoopEvent(
              type: 'system',
              text:
                  'Auto-compacted ${compacted.compactedCount} message(s) to preserve context budget.',
            ),
          );
        }
      }

      final resp = await router.chatCompletion(
        providers: activeProviders,
        messages: messages,
        tools: toolSchemas,
        enableStreaming: enableStreaming,
        isCancelled: () => _cancelled,
        onProviderActive: (name, model) {
          onEvent(
            AgentLoopEvent(
              type: 'provider_active',
              text: '$name · $model',
              providerName: name,
              model: model,
            ),
          );
        },
        onDelta: (delta) {
          onEvent(AgentLoopEvent(type: 'assistant_delta', text: delta));
        },
        onRateLimit: (name, cd) {
          onEvent(
            AgentLoopEvent(
              type: 'rate_limit',
              text:
                  'Provider "$name" rate-limited (429). Cooldown ${cd}s — switching…',
              providerName: name,
            ),
          );
        },
        onFailover: (name, code, reason) {
          onEvent(
            AgentLoopEvent(
              type: 'provider_switching',
              text: 'Switching from $name ($reason)…',
              providerName: name,
            ),
          );
        },
        onWaitingCooldown: (sec) {
          onEvent(
            AgentLoopEvent(
              type: 'waiting_cooldown',
              text: 'All keys cooling down — resuming in ${sec}s…',
            ),
          );
        },
      );

      // Token accounting. The router has always reported these; until the
      // usage tracker existed nothing consumed them.
      onUsage?.call(
        UsageReport(
          provider: resp.providerName,
          model: resp.model,
          promptTokens: resp.promptTokens,
          completionTokens: resp.completionTokens,
        ),
      );

      // Dual Tool-Call Parser: native OpenAI tool_calls OR XML/JSON fallback
      var toolCalls = resp.toolCalls;
      var assistantText = resp.content;
      if (toolCalls.isEmpty && assistantText.isNotEmpty) {
        final parsed = ToolCallParser.extractFromText(assistantText);
        if (parsed.calls.isNotEmpty) {
          toolCalls = parsed.calls;
          assistantText = parsed.cleanedText;
        }
      }

      if (assistantText.isNotEmpty) {
        onEvent(
          AgentLoopEvent(
            type: 'assistant',
            text: assistantText,
            providerName: resp.providerName,
            model: resp.model,
          ),
        );
      }

      if (toolCalls.isEmpty) {
        // Guard against silent premature completion with an empty assistant reply (BUG-04).
        if (assistantText.trim().isEmpty && step < maxSteps) {
          if (emptyRetries < 2) {
            emptyRetries++;
            if (activeProviders.length > 1) {
              activeProviders = [
                ...activeProviders.sublist(1),
                activeProviders.first,
              ];
            }
            onEvent(
              AgentLoopEvent(
                type: 'system',
                text:
                    'Empty response from ${resp.providerName} — retrying ($emptyRetries/2)…',
              ),
            );
            messages.add({
              'role': 'user',
              'content':
                  'Your previous reply was empty. Continue executing the remaining steps with tool calls, or clearly summarize what is completed and what is blocked.',
            });
            continue;
          }
          onEvent(
            const AgentLoopEvent(
              type: 'system',
              text:
                  'Run stopped: model returned repeated empty responses before completing the task.',
            ),
          );
          await _logJournal(
            sessionId,
            JournalEventType.runCompleted,
            step,
            'Incomplete: repeated empty assistant responses',
          );
          return;
        }
        emptyRetries = 0;

        // Smart Auto-Verify only when real source-code files were modified
        if (mutatedCodeFiles &&
            !verifyPrompted &&
            mode != AgentMode.ask &&
            tools.commandHook != null &&
            step < maxSteps - 1) {
          verifyPrompted = true;
          messages.add({'role': 'assistant', 'content': assistantText});
          messages.add({
            'role': 'user',
            'content':
                'You modified source code files in this task. Before concluding, run a quick verification check (e.g., analyzer/tests/syntax check) using `run_command` or confirm briefly if none applies.',
          });
          continue;
        }

        // If Plan mode truncated inside an unclosed ```dodroide-plan fence, emit a clear notice (BUG-11).
        if (mode == AgentMode.planning &&
            assistantText.contains('```dodroide-plan') &&
            '```'.allMatches(assistantText).length.isOdd) {
          onEvent(
            const AgentLoopEvent(
              type: 'system',
              text:
                  'Note: Plan reply reached output length limit before closing; inspect saved active_plan.json or ask to continue.',
            ),
          );
        }

        await _logJournal(
          sessionId,
          JournalEventType.runCompleted,
          step,
          'Completed',
        );
        return;
      }
      emptyRetries = 0;

      messages.add({
        'role': 'assistant',
        'content': assistantText,
        'tool_calls': toolCalls
            .map(
              (tc) => {
                'id': tc.id,
                'type': 'function',
                'function': {'name': tc.name, 'arguments': tc.argumentsJson},
              },
            )
            .toList(),
      });

      for (final call in toolCalls) {
        if (_cancelled) break;
        final args = call.parsedArguments;
        onEvent(
          AgentLoopEvent(
            type: 'tool_call',
            text: 'Tool: ${call.name}',
            toolName: call.name,
            toolArgs: args,
          ),
        );

        // Hard tool-gate enforcement by active mode (cannot be bypassed by model text).
        if (!tools.registry.isAllowedInMode(mode, call.name)) {
          final msg = modeBlockedMessage(mode, call.name);
          onEvent(
            AgentLoopEvent(
              type: 'tool_denied',
              text: msg,
              toolName: call.name,
              approved: false,
            ),
          );
          messages.add({
            'role': 'tool',
            'tool_call_id': call.id,
            'content': msg,
          });
          continue;
        }

        final provider = tools.registry.lookup(call.name);
        final mcpProvider = provider is McpToolProvider ? provider : null;
        final mcpServerName = mcpProvider?.serverName;

        final decision = permissions.evaluate(
          call.name,
          args,
          mcpServerName: mcpServerName,
        );
        if (decision == ToolPermissionDecision.deny) {
          final msg = 'Denied by permissions.json: ${call.name}';
          onEvent(
            AgentLoopEvent(
              type: 'tool_denied',
              text: msg,
              toolName: call.name,
              approved: false,
            ),
          );
          messages.add({
            'role': 'tool',
            'tool_call_id': call.id,
            'content': msg,
          });
          continue;
        }

        if (decision == ToolPermissionDecision.ask) {
          await _logJournal(
            sessionId,
            JournalEventType.approvalPending,
            step,
            'Waiting for ${call.name}',
          );
          // Approval cards identify an MCP tool as "<server>:<tool>" rather
          // than by its internal mcp__ registry name.
          final approved = await requestApproval(
            provider?.displayName ?? call.name,
            args,
            mcpServerName == null
                ? '${call.name}(${call.argumentsJson})'
                : 'MCP server "$mcpServerName" → ${mcpProvider!.remoteName}\n'
                      '${call.argumentsJson}',
          );
          await _logJournal(
            sessionId,
            JournalEventType.approvalResolved,
            step,
            '${call.name} ${approved ? 'approved' : 'denied'}',
          );
          if (!approved) {
            final msg = 'User denied ${call.name}.';
            onEvent(
              AgentLoopEvent(
                type: 'tool_denied',
                text: msg,
                toolName: call.name,
                approved: false,
              ),
            );
            messages.add({
              'role': 'tool',
              'tool_call_id': call.id,
              'content': msg,
            });
            continue;
          }
        }

        final rawResult = await tools.execute(call.name, args);
        if (call.name == 'write_file' || call.name == 'edit_file') {
          final p = ((args['path'] as String?) ?? '').toLowerCase();
          final ext = p.contains('.') ? p.split('.').last : '';
          if (codeExts.contains(ext)) {
            mutatedCodeFiles = true;
          }
        }

        // Redact before bounding, so a key cannot survive by sitting past the
        // truncation point, and before the result reaches either the UI or the
        // provider payload below.
        final guarded = tools.context.guard.redact(rawResult);
        final bounded = guarded.length > inlineOutputLimit
            ? '${guarded.substring(0, inlineOutputLimit)}\n...[truncated]'
            : guarded;

        // Stuck-loop detector: escalate to Tier-1 coding model after 2 repeat failures
        if (bounded.startsWith('Error:')) {
          final sig = '${call.name}::${args['path'] ?? ''}';
          if (sig == lastFailureSig) {
            repeatFailureCount++;
          } else {
            lastFailureSig = sig;
            repeatFailureCount = 1;
          }
          if (repeatFailureCount >= 2) {
            activeProviders = List<ProviderEndpoint>.from(activeProviders)
              ..sort((a, b) => a.tier.compareTo(b.tier));
            onEvent(
              AgentLoopEvent(
                type: 'system',
                text:
                    'Repeated error detected on ${call.name} — escalating to Tier-1 coding model with recovery hint.',
              ),
            );
            messages.add({
              'role': 'tool',
              'tool_call_id': call.id,
              'content':
                  '$bounded\n[HARNESS HINT]: This failed $repeatFailureCount times. Inspect the file with read_file or choose a different approach.',
            });
            continue;
          }
        } else {
          lastFailureSig = null;
          repeatFailureCount = 0;
        }

        onEvent(
          AgentLoopEvent(
            type: 'tool_result',
            text: bounded,
            toolName: call.name,
            toolArgs: args,
            toolOutput: bounded,
            approved: true,
          ),
        );
        await _logJournal(
          sessionId,
          JournalEventType.stepProgress,
          step,
          'Executed ${call.name}',
        );
        messages.add({
          'role': 'tool',
          'tool_call_id': call.id,
          'content': bounded,
        });
      }
    }

    await _logJournal(
      sessionId,
      JournalEventType.runCompleted,
      maxSteps,
      'Reached max steps ($maxSteps)',
    );
  }

  Future<void> _logJournal(
    String sessionId,
    JournalEventType type,
    int stepIndex,
    String summary, {
    Map<String, dynamic> payload = const {},
  }) async {
    if (journal == null) return;
    try {
      await journal!.append(
        projectRelativeRoot,
        JournalEvent(
          sessionId: sessionId,
          projectName: projectName,
          type: type,
          stepIndex: stepIndex,
          summary: summary,
          timestamp: DateTime.now(),
          payload: payload,
        ),
      );
    } catch (_) {}
  }
}
