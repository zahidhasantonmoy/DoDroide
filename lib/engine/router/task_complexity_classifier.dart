import 'router_v2_models.dart';

/// Pure-code task complexity classifier (§8 Cost-cutting playbook).
///
/// Rules (zero API cost):
/// - `locked_files > 3` OR
/// - `estimated_diff_lines > 200` OR
/// - keywords (`refactor`, `architecture`, `migration`, `concurrent`) OR
/// - `deps > 2`
/// → [RouterTaskType.codeHard], otherwise [RouterTaskType.codeSimple].
class TaskComplexityClassification {
  const TaskComplexityClassification({
    required this.taskType,
    required this.reasons,
  });

  final RouterTaskType taskType;
  final List<String> reasons;

  bool get isHard => taskType == RouterTaskType.codeHard;

  String toLogSummary() => isHard
      ? 'classifier: code_hard (${reasons.join(', ')})'
      : 'classifier: code_simple';
}

class TaskComplexityClassifier {
  const TaskComplexityClassifier();

  static final RegExp _hardKeywordsRe = RegExp(
    r'\b(refactor|architecture|migration|concurrent)\b',
    caseSensitive: false,
  );

  TaskComplexityClassification classify({
    required String title,
    String detail = '',
    List<String> lockedFiles = const [],
    List<String> deps = const [],
    int estimatedDiffLines = 0,
  }) {
    final reasons = <String>[];

    if (lockedFiles.length > 3) {
      reasons.add('locked_files=${lockedFiles.length}>3');
    }
    if (estimatedDiffLines > 200) {
      reasons.add('est_diff=$estimatedDiffLines>200');
    }
    if (deps.length > 2) {
      reasons.add('deps=${deps.length}>2');
    }

    final combined = '$title $detail';
    final kwMatch = _hardKeywordsRe.firstMatch(combined);
    if (kwMatch != null) {
      reasons.add('keyword=${kwMatch.group(0)!.toLowerCase()}');
    }

    if (reasons.isNotEmpty) {
      return TaskComplexityClassification(
        taskType: RouterTaskType.codeHard,
        reasons: reasons,
      );
    }

    return const TaskComplexityClassification(
      taskType: RouterTaskType.codeSimple,
      reasons: [],
    );
  }
}
