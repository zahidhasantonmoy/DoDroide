import 'goal_models.dart';
import 'goal_protocols.dart';
import 'role_model_router.dart';

/// Result of a Supervisor call paired with token usage and raw JSON output.
class SupervisorCallResult<T> {
  const SupervisorCallResult({
    required this.value,
    required this.rawOutput,
    required this.tokensUsed,
    required this.model,
  });

  final T value;
  final String rawOutput;
  final int tokensUsed;
  final String model;
}

/// Thrown after 3 consecutive unparseable JSON responses from Supervisor (§8).
class SupervisorJsonBlockedException implements Exception {
  const SupervisorJsonBlockedException(this.rawOutput, this.lastError);

  final String rawOutput;
  final Object lastError;

  @override
  String toString() =>
      'Supervisor returned invalid JSON 3 times: $lastError';
}

/// Stateless AI Supervisor role (§4 & §13).
///
/// Bound to the `supervisor` role chain at temperature `0.2`, never executes
/// tools, and emits strict JSON decisions via the repair -> strict retry ->
/// provider rotation -> blocked pipeline.
class SupervisorRole {
  const SupervisorRole({
    required this.roleRouter,
    this.temperature = 0.2,
    this.onRawOutput,
  });

  final RoleModelRouter roleRouter;
  final double temperature;
  final void Function(String action, String rawOutput, bool ok)? onRawOutput;

  Future<SupervisorCallResult<List<GoalTask>>> planGoal({
    required String goal,
    required String agentsMd,
    required String fileTreeSummary,
    required String readmeTail,
    bool Function()? isCancelled,
  }) {
    final prompt = GoalProtocols.buildPlannerPrompt(
      goal: goal,
      agentsMd: agentsMd,
      fileTreeSummary: fileTreeSummary,
      readmeTail: readmeTail,
    );
    return _callStrictJson<List<GoalTask>>(
      action: 'plan',
      userPrompt: prompt,
      parser: GoalProtocols.parsePlan,
      isCancelled: isCancelled,
    );
  }

  Future<SupervisorCallResult<SupervisorDecision>> reviewTask({
    required GoalRecord goal,
    required GoalTask task,
    required String workerSummary,
    required String diffText,
    required String verifyTail,
    required GoalVerdict? verdict,
    List<String> scopeMessages = const [],
    bool Function()? isCancelled,
  }) {
    final prompt = GoalProtocols.buildReviewerPrompt(
      goal: goal,
      task: task,
      workerSummary: workerSummary,
      diffText: diffText,
      verifyTail: verifyTail,
      verdict: verdict,
      scopeMessages: scopeMessages,
    );
    return _callStrictJson<SupervisorDecision>(
      action: 'review:${task.id}',
      userPrompt: prompt,
      parser: GoalProtocols.parseDecision,
      isCancelled: isCancelled,
    );
  }

  Future<SupervisorCallResult<List<SupervisorDecision>>> reviewBatch({
    required GoalRecord goal,
    required List<Map<String, dynamic>> taskResults,
    bool Function()? isCancelled,
  }) {
    final prompt = GoalProtocols.buildBatchReviewerPrompt(
      goal: goal,
      taskResults: taskResults,
    );
    return _callStrictJson<List<SupervisorDecision>>(
      action: 'review_batch',
      userPrompt: prompt,
      parser: GoalProtocols.parseBatchDecisions,
      isCancelled: isCancelled,
    );
  }

  Future<SupervisorCallResult<SupervisorDecision>> revisePlan({
    required GoalRecord goal,
    required String scopeMessage,
    bool Function()? isCancelled,
  }) {
    final syntheticTask = goal.plan.isNotEmpty
        ? goal.plan.last
        : const GoalTask(id: 'T0', title: 'Scope revision');
    return reviewTask(
      goal: goal,
      task: syntheticTask,
      workerSummary: 'User requested scope revision: $scopeMessage',
      diffText: '',
      verifyTail: '',
      verdict: null,
      scopeMessages: [scopeMessage],
      isCancelled: isCancelled,
    );
  }

  Future<SupervisorCallResult<T>> _callStrictJson<T>({
    required String action,
    required String userPrompt,
    required T Function(String raw) parser,
    bool Function()? isCancelled,
  }) async {
    var totalTokens = 0;
    String lastRaw = '';
    Object? lastError;

    for (var attempt = 0; attempt < 3; attempt++) {
      final messages = <Map<String, dynamic>>[
        {'role': 'system', 'content': GoalProtocols.supervisorSystemPrompt},
        {'role': 'user', 'content': userPrompt},
        if (attempt > 0) ...[
          {'role': 'assistant', 'content': lastRaw},
          {'role': 'user', 'content': GoalProtocols.strictJsonRetryPrompt},
        ],
      ];

      final resp = await roleRouter.completeForRole(
        role: GoalAiRole.supervisor,
        messages: messages,
        temperature: temperature,
        isCancelled: isCancelled,
        skipBackoffDelay: true,
      );
      totalTokens += resp.promptTokens + resp.completionTokens;
      lastRaw = resp.content;

      try {
        final parsed = parser(lastRaw);
        onRawOutput?.call(action, lastRaw, true);
        return SupervisorCallResult<T>(
          value: parsed,
          rawOutput: lastRaw,
          tokensUsed: totalTokens,
          model: resp.model,
        );
      } catch (e) {
        lastError = e;
        onRawOutput?.call(action, lastRaw, false);
        roleRouter.rotateRole(GoalAiRole.supervisor);
      }
    }

    throw SupervisorJsonBlockedException(
      lastRaw,
      lastError ?? const FormatException('Unparseable Supervisor JSON'),
    );
  }
}
