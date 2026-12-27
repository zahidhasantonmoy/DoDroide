import 'dart:convert';
import '../tool_call_parser.dart';
import 'goal_models.dart';

/// Strict JSON decision emitted by the Supervisor Reviewer (§13.2).
class SupervisorDecision {
  const SupervisorDecision({
    required this.decision,
    required this.taskId,
    required this.acceptanceMet,
    required this.directive,
    required this.reason,
    this.updatedPlan,
    this.rawOutput,
  });

  final SupervisorDecisionKind decision;
  final String taskId;
  final bool acceptanceMet;
  final String directive;
  final String reason;
  final List<GoalTask>? updatedPlan;
  final String? rawOutput;

  Map<String, dynamic> toJson() => {
    'decision': _decisionToWire(decision),
    'task_id': taskId,
    'acceptance_met': acceptanceMet,
    'directive': directive,
    'reason': reason,
    'updated_plan': updatedPlan?.map((e) => e.toJson()).toList(),
  };

  static String _decisionToWire(SupervisorDecisionKind d) => switch (d) {
    SupervisorDecisionKind.nextTask => 'next_task',
    SupervisorDecisionKind.retryTask => 'retry_task',
    SupervisorDecisionKind.revisePlan => 'revise_plan',
    SupervisorDecisionKind.blocked => 'blocked',
    SupervisorDecisionKind.done => 'done',
  };

  static SupervisorDecisionKind _decisionFromWire(String raw) => switch (raw) {
    'next_task' => SupervisorDecisionKind.nextTask,
    'retry_task' => SupervisorDecisionKind.retryTask,
    'revise_plan' => SupervisorDecisionKind.revisePlan,
    'blocked' => SupervisorDecisionKind.blocked,
    'done' => SupervisorDecisionKind.done,
    _ => throw FormatException('Unknown supervisor decision: "$raw"'),
  };

  factory SupervisorDecision.fromJson(
    Map<String, dynamic> json, {
    String? rawOutput,
  }) {
    final decStr = json['decision']?.toString().trim() ?? '';
    if (decStr.isEmpty) {
      throw const FormatException('Missing required field "decision"');
    }
    final kind = _decisionFromWire(decStr);
    List<GoalTask>? updatedPlan;
    if (json['updated_plan'] is List) {
      updatedPlan = (json['updated_plan'] as List)
          .whereType<Map<String, dynamic>>()
          .map(GoalTask.fromJson)
          .toList();
    }
    if (kind == SupervisorDecisionKind.revisePlan &&
        (updatedPlan == null || updatedPlan.isEmpty)) {
      throw const FormatException(
        'revise_plan requires non-empty "updated_plan" array',
      );
    }
    return SupervisorDecision(
      decision: kind,
      taskId: (json['task_id'] ?? '').toString(),
      acceptanceMet: json['acceptance_met'] == true,
      directive: (json['directive'] ?? '').toString(),
      reason: (json['reason'] ?? '').toString(),
      updatedPlan: updatedPlan,
      rawOutput: rawOutput,
    );
  }
}

/// Normative JSON prompt builders and resilient parsers for §13.
class GoalProtocols {
  const GoalProtocols._();

  /// Verbatim Supervisor system prompt required by §13.2.
  static const String supervisorSystemPrompt =
      'You are the Supervisor of an autonomous coding agent (DoDroide Goal Mode). '
      'You never execute work yourself. You receive a goal, a task plan with '
      'acceptance criteria, and the result of the current task. Reply with ONLY one '
      'JSON object matching the requested schema — no prose, no markdown fences. '
      'Decision rules: choose next_task only if every acceptance criterion of the '
      'current task is actually met (a verify command that failed means NOT met); '
      'choose retry_task with a specific repair directive if the task failed and '
      'attempts are below the limit; choose revise_plan if the plan itself is wrong '
      'or incomplete (include updated_plan, keeping completed tasks); choose blocked '
      'only when genuine user input or a permission is required; choose done when '
      'all tasks are done and no further work is needed. Never invent work outside '
      'the goal. Never approve criteria that were not demonstrably met. You receive '
      'verifier verdicts; do not re-litigate evidence, but you may order a third '
      'run if verdicts conflict.';

  /// Strict retry nudge sent when an AI role emits malformed JSON (§8 / §13).
  static const String strictJsonRetryPrompt =
      'Reply with ONLY the JSON object.';

  static const String verifierSystemPrompt =
      'You are the independent Verifier (QA) of DoDroide Goal Mode. '
      'You grade ONLY from the task spec, acceptance criteria, diff, verify output, '
      'and goal journal. Reply with ONLY one JSON object matching: '
      '{"verdict":"pass|fail","items":[{"criterion":"...","pass":true,"evidence":"file:line or output excerpt"}],"adversarial_notes":"edge cases missed, <=80 words"}. '
      'No prose, no markdown fences.';

  static String buildPlannerPrompt({
    required String goal,
    required String agentsMd,
    required String fileTreeSummary,
    required String readmeTail,
  }) {
    final trimmedReadme = _tailLines(readmeTail, 200);
    return '''
Create a minimal, parallelizable task DAG plan for this goal.

GOAL: $goal

RULES:
- Emit 3 to 12 tasks (fewer only if the goal is genuinely trivial).
- Output ONLY JSON: {"tasks":[{"id":"T1","title":"...","detail":"...","acceptance":["concrete criterion"],"verify_cmd":"cmd or null","deps":[],"locked_files":["paths this task will touch"]}]}
- Keep `deps` minimal (only true ordering dependencies).
- Independent tasks must NOT share `locked_files`.
- Every task must have >=1 concrete verifiable criterion.
- The final task must run the full test suite and fix failures.

AGENTS.md:
$agentsMd

FILE TREE:
$fileTreeSummary

README (tail <=200 lines):
$trimmedReadme
''';
  }

  static String buildReviewerPrompt({
    required GoalRecord goal,
    required GoalTask task,
    required String workerSummary,
    required String diffText,
    required String verifyTail,
    required GoalVerdict? verdict,
    List<String> scopeMessages = const [],
  }) {
    final payload = {
      'goal': goal.goal,
      'task': {
        'id': task.id,
        'title': task.title,
        'acceptance': task.acceptance,
        'attempts': task.attempts,
        'max_retries': goal.budget.maxRetries,
      },
      'worker_summary': _truncateWords(workerSummary, 150),
      'diff': _tailLines(diffText, 400),
      'verify_output_tail': _tailLines(verifyTail, 100),
      'verifier_verdict': verdict?.toJson(),
      if (scopeMessages.isNotEmpty) 'inbox_scope_messages': scopeMessages,
      'remaining_tasks': goal.plan
          .where((t) => t.status != GoalTaskStatus.done)
          .map((t) => {'id': t.id, 'title': t.title, 'status': t.status.name})
          .toList(),
    };
    return 'Review this completed task and reply with ONLY one JSON decision object '
        'matching {"decision":"next_task|retry_task|revise_plan|blocked|done",'
        '"task_id":"${task.id}","acceptance_met":true,"directive":"...","reason":"...","updated_plan":null}.\n\n'
        '${jsonEncode(payload)}';
  }

  static String buildBatchReviewerPrompt({
    required GoalRecord goal,
    required List<Map<String, dynamic>> taskResults,
  }) {
    return 'Review these ${taskResults.length} finished tasks in ONE call. '
        'Reply with ONLY a JSON array of decision objects matching '
        '[{"decision":"next_task|retry_task|revise_plan|blocked|done",'
        '"task_id":"T...","acceptance_met":true,"directive":"...","reason":"...","updated_plan":null}].\n\n'
        '${jsonEncode({'goal': goal.goal, 'results': taskResults})}';
  }

  /// Strict blind Verifier prompt builder (§4 & §13.4).
  ///
  /// Deliberately has NO parameter for `workerSummary` or worker transcript so
  /// separation of duties is enforced by the type signature itself.
  static String buildVerifierPrompt({
    required GoalTask task,
    required String diffText,
    required String verifyOutput,
    required String journalTail,
  }) {
    return '''
Verify task ${task.id}: ${task.title}

SPEC:
${task.detail}

ACCEPTANCE CHECKLIST:
${task.acceptance.map((a) => '- $a').join('\n')}

DIFF:
${_tailLines(diffText, 400)}

VERIFY OUTPUT:
${_tailLines(verifyOutput, 100)}

GOAL JOURNAL (tail):
${_tailLines(journalTail, 30)}
''';
  }

  /// Extracts and repairs a single JSON object or array from model output.
  static dynamic decodeRepairedJson(String raw) {
    final cleaned = _stripFences(raw.trim());
    final repaired = ToolCallParser.repairJson(cleaned);
    try {
      return jsonDecode(repaired);
    } catch (_) {
      // Fallback: slice from first `{`/`[` to last `}`/`]`.
      final objStart = repaired.indexOf('{');
      final arrStart = repaired.indexOf('[');
      int start = -1;
      String closeChar = '}';
      if (objStart >= 0 && (arrStart < 0 || objStart < arrStart)) {
        start = objStart;
        closeChar = '}';
      } else if (arrStart >= 0) {
        start = arrStart;
        closeChar = ']';
      }
      if (start < 0) rethrow;
      final end = repaired.lastIndexOf(closeChar);
      if (end <= start) rethrow;
      final sliced = ToolCallParser.repairJson(
        repaired.substring(start, end + 1),
      );
      return jsonDecode(sliced);
    }
  }

  static List<GoalTask> parsePlan(String raw) {
    final decoded = decodeRepairedJson(raw);
    List<dynamic>? rawTasks;
    if (decoded is Map<String, dynamic> && decoded['tasks'] is List) {
      rawTasks = decoded['tasks'] as List;
    } else if (decoded is List) {
      rawTasks = decoded;
    }
    if (rawTasks == null || rawTasks.isEmpty) {
      throw const FormatException('Planner JSON must contain non-empty "tasks"');
    }
    final tasks = rawTasks
        .whereType<Map<String, dynamic>>()
        .map(GoalTask.fromJson)
        .where((t) => t.id.isNotEmpty && t.title.isNotEmpty)
        .toList();
    if (tasks.isEmpty) {
      throw const FormatException('Planner JSON contained zero valid tasks');
    }
    return tasks;
  }

  static SupervisorDecision parseDecision(String raw) {
    final decoded = decodeRepairedJson(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Supervisor decision must be a JSON object');
    }
    return SupervisorDecision.fromJson(decoded, rawOutput: raw);
  }

  static List<SupervisorDecision> parseBatchDecisions(String raw) {
    final decoded = decodeRepairedJson(raw);
    if (decoded is List) {
      return decoded
          .whereType<Map<String, dynamic>>()
          .map((m) => SupervisorDecision.fromJson(m, rawOutput: raw))
          .toList();
    }
    if (decoded is Map<String, dynamic>) {
      return [SupervisorDecision.fromJson(decoded, rawOutput: raw)];
    }
    throw const FormatException('Batch review must return a JSON array');
  }

  static GoalVerdict parseVerdict(String raw) {
    final decoded = decodeRepairedJson(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Verifier verdict must be a JSON object');
    }
    return GoalVerdict.fromJson(decoded);
  }

  static String _stripFences(String raw) {
    final m = RegExp(
      r'^```(?:json)?\s*\n?([\s\S]*?)\n?```$',
      caseSensitive: false,
    ).firstMatch(raw);
    return m != null ? m.group(1)!.trim() : raw;
  }

  static String _tailLines(String text, int maxLines) {
    final lines = text.split('\n');
    if (lines.length <= maxLines) return text;
    return lines.sublist(lines.length - maxLines).join('\n');
  }

  static String _truncateWords(String text, int maxWords) {
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.length <= maxWords) return text;
    return '${words.take(maxWords).join(' ')}…';
  }
}
