import 'dart:async';
import 'llm_router.dart';
import 'permission_evaluator.dart';
import 'rules_skills_loader.dart';
import 'session_journal.dart';
import 'tools/agent_tools.dart';

enum AgentMode { fast, planning, ask }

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
  });

  final String
  type; // assistant | tool_call | tool_result | tool_denied | system | rate_limit
  final String text;
  final String? toolName;
  final Map<String, dynamic>? toolArgs;
  final String? toolOutput;
  final bool? approved;
}

/// Core multi-step agent loop wired to LLM router, permission gate, tools, snapshots, and journal.
class AgentLoop {
  AgentLoop({
    required this.router,
    required this.tools,
    required this.permissions,
    required this.rulesLoader,
    this.journal,
    this.projectRelativeRoot = '',
    this.projectName = 'project',
    this.maxSteps = 8,
    this.inlineOutputLimit = 4096,
  });

  final LlmRouter router;
  final AgentTools tools;
  final PermissionEvaluator permissions;
  final RulesSkillsLoader rulesLoader;
  final SessionJournal? journal;
  final String projectRelativeRoot;
  final String projectName;
  final int maxSteps;
  final int inlineOutputLimit;

  bool _cancelled = false;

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
    final systemPrompt = await rulesLoader.buildSystemContext(
      projectRelativeRoot: projectRelativeRoot,
    );
    final modeHint = switch (mode) {
      AgentMode.planning =>
        '\nMode: PLANNING. Present a clear step-by-step plan before mutating files.',
      AgentMode.ask => '\nMode: ASK (read-only). Do NOT write or edit files.',
      AgentMode.fast =>
        '\nMode: FAST. Execute concisely using tools when needed.',
    };

    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': '$systemPrompt$modeHint'},
      ...conversation,
    ];

    final toolSchemas = mode == AgentMode.ask
        ? AgentTools.schemas()
              .where(
                (t) => const {
                  'read_file',
                  'list_dir',
                  'search_files',
                  'web_fetch',
                }.contains((t['function'] as Map)['name']),
              )
              .toList()
        : AgentTools.schemas();

    await _logJournal(
      sessionId,
      JournalEventType.runStarted,
      0,
      'Agent run started (${mode.name})',
    );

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

      final resp = await router.chatCompletion(
        providers: providers,
        messages: messages,
        tools: toolSchemas,
        onRateLimit: (name, cd) {
          onEvent(
            AgentLoopEvent(
              type: 'rate_limit',
              text:
                  'Provider "$name" rate-limited (429). Cooldown ${cd}s — trying fallback…',
            ),
          );
        },
      );

      if (resp.content.isNotEmpty) {
        onEvent(AgentLoopEvent(type: 'assistant', text: resp.content));
      }

      if (resp.toolCalls.isEmpty) {
        await _logJournal(
          sessionId,
          JournalEventType.runCompleted,
          step,
          'Completed',
        );
        return;
      }

      messages.add({
        'role': 'assistant',
        'content': resp.content,
        'tool_calls': resp.toolCalls
            .map(
              (tc) => {
                'id': tc.id,
                'type': 'function',
                'function': {'name': tc.name, 'arguments': tc.argumentsJson},
              },
            )
            .toList(),
      });

      for (final call in resp.toolCalls) {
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

        final decision = permissions.evaluate(call.name, args);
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
          final approved = await requestApproval(
            call.name,
            args,
            '${call.name}(${call.argumentsJson})',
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
        final bounded = rawResult.length > inlineOutputLimit
            ? '${rawResult.substring(0, inlineOutputLimit)}\n...[truncated]'
            : rawResult;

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
      'Reached max steps',
    );
  }

  Future<void> _logJournal(
    String sessionId,
    JournalEventType type,
    int stepIndex,
    String summary,
  ) async {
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
        ),
      );
    } catch (_) {}
  }
}
