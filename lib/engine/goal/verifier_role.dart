import 'goal_models.dart';
import 'goal_protocols.dart';
import 'role_model_router.dart';

/// Result of a blind Verifier QA call (§4 & §13.4).
class VerifierCallResult {
  const VerifierCallResult({
    required this.verdict,
    required this.rawOutput,
    required this.tokensUsed,
    required this.model,
  });

  final GoalVerdict verdict;
  final String rawOutput;
  final int tokensUsed;
  final String model;
}

/// Independent Verifier (QA) role (§4, §11, §13.4).
///
/// Separation of duties is strictly enforced: [verifyTask] does NOT accept
/// `workerSummary` or the Worker's conversation transcript — only the task
/// spec, acceptance checklist, diff, verify output, and goal journal tail.
class VerifierRole {
  const VerifierRole({
    required this.roleRouter,
    this.onRawOutput,
  });

  final RoleModelRouter roleRouter;
  final void Function(String action, String rawOutput, bool ok)? onRawOutput;

  /// Verifies a single task blind to the Worker's self-assessment.
  Future<VerifierCallResult> verifyTask({
    required GoalTask task,
    required String diffText,
    required String verifyOutput,
    required String journalTail,
    bool Function()? isCancelled,
  }) async {
    final prompt = GoalProtocols.buildVerifierPrompt(
      task: task,
      diffText: diffText,
      verifyOutput: verifyOutput,
      journalTail: journalTail,
    );
    return _callStrictVerdict(
      action: 'verify:${task.id}',
      userPrompt: prompt,
      isCancelled: isCancelled,
    );
  }

  /// Handles flaky verification (§8): if two runs contradict each other, runs
  /// a 3rd time and returns the majority verdict (marking `flaky: true` if
  /// still unstable).
  Future<VerifierCallResult> verifyWithFlakyCheck({
    required GoalTask task,
    required String diffText,
    required String verifyOutput,
    required String journalTail,
    required Future<String> Function()? rerunVerifyCmd,
    bool Function()? isCancelled,
  }) async {
    final first = await verifyTask(
      task: task,
      diffText: diffText,
      verifyOutput: verifyOutput,
      journalTail: journalTail,
      isCancelled: isCancelled,
    );
    if (first.verdict.pass || rerunVerifyCmd == null) {
      return first;
    }

    final secondOut = await rerunVerifyCmd();
    final second = await verifyTask(
      task: task,
      diffText: diffText,
      verifyOutput: secondOut,
      journalTail: journalTail,
      isCancelled: isCancelled,
    );
    if (second.verdict.pass == first.verdict.pass) {
      return second;
    }

    // Contradictory verdicts -> run 3rd time for majority.
    final thirdOut = await rerunVerifyCmd();
    final third = await verifyTask(
      task: task,
      diffText: diffText,
      verifyOutput: thirdOut,
      journalTail: journalTail,
      isCancelled: isCancelled,
    );
    final passCount = [
      first.verdict.pass,
      second.verdict.pass,
      third.verdict.pass,
    ].where((p) => p).length;
    final majorityPass = passCount >= 2;
    return VerifierCallResult(
      verdict: GoalVerdict(
        pass: majorityPass,
        items: third.verdict.items,
        adversarialNotes:
            'Flaky verdict resolved by 3-run majority ($passCount/3 pass). ${third.verdict.adversarialNotes}',
        flaky: true,
      ),
      rawOutput: third.rawOutput,
      tokensUsed: first.tokensUsed + second.tokensUsed + third.tokensUsed,
      model: third.model,
    );
  }

  /// Final Goal Checklist (§11.3) — one independent call re-reading the
  /// original goal against the full diff, verify output, and journal.
  Future<VerifierCallResult> verifyFinalGoal({
    required GoalRecord goal,
    required String fullDiffSummary,
    required String fullTestOutput,
    required String journalTail,
    required bool secretGuardClean,
    bool Function()? isCancelled,
  }) async {
    final synthetic = GoalTask(
      id: 'FINAL',
      title: 'Final goal checklist',
      detail: 'Re-read the original goal: "${goal.goal}". '
          'Files changed: ${goal.filesChanged.join(', ')}. '
          'Secret guard clean: $secretGuardClean.',
      acceptance: const [
        'Full test suite passes',
        'Build passes',
        'Secret guard clean over the whole diff',
        'Goal statement matches delivered changes and journal decisions',
      ],
    );
    return verifyTask(
      task: synthetic,
      diffText: fullDiffSummary,
      verifyOutput: fullTestOutput,
      journalTail: journalTail,
      isCancelled: isCancelled,
    );
  }

  Future<VerifierCallResult> _callStrictVerdict({
    required String action,
    required String userPrompt,
    bool Function()? isCancelled,
  }) async {
    var totalTokens = 0;
    String lastRaw = '';
    Object? lastError;

    for (var attempt = 0; attempt < 3; attempt++) {
      final messages = <Map<String, dynamic>>[
        {'role': 'system', 'content': GoalProtocols.verifierSystemPrompt},
        {'role': 'user', 'content': userPrompt},
        if (attempt > 0) ...[
          {'role': 'assistant', 'content': lastRaw},
          {'role': 'user', 'content': GoalProtocols.strictJsonRetryPrompt},
        ],
      ];

      final resp = await roleRouter.completeForRole(
        role: GoalAiRole.verifier,
        messages: messages,
        temperature: 0.1,
        isCancelled: isCancelled,
        skipBackoffDelay: true,
      );
      totalTokens += resp.promptTokens + resp.completionTokens;
      lastRaw = resp.content;

      try {
        final verdict = GoalProtocols.parseVerdict(lastRaw);
        onRawOutput?.call(action, lastRaw, true);
        return VerifierCallResult(
          verdict: verdict,
          rawOutput: lastRaw,
          tokensUsed: totalTokens,
          model: resp.model,
        );
      } catch (e) {
        lastError = e;
        onRawOutput?.call(action, lastRaw, false);
        roleRouter.rotateRole(GoalAiRole.verifier);
      }
    }

    return VerifierCallResult(
      verdict: GoalVerdict(
        pass: false,
        items: const [],
        adversarialNotes: 'Verifier returned invalid JSON 3 times: $lastError',
      ),
      rawOutput: lastRaw,
      tokensUsed: totalTokens,
      model: 'unknown',
    );
  }
}
