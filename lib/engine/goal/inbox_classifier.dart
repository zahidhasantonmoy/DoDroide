import 'goal_models.dart';

/// Pure rule-based Inbox message classifier (zero AI calls) (§6).
///
/// Classifies mid-run user messages into:
/// - `control`: stop / pause / resume / skip → immediate
/// - `currentTask`: mentions active task's files or commands → injected at
///   next step boundary prefixed with priority instruction
/// - `scope`: adds / removes / changes requirements → Supervisor `revise_plan`
/// - `info`: everything else → appended to `journal.md`
class InboxClassifier {
  const InboxClassifier();

  static const String userPriorityPrefix =
      'USER INSTRUCTION (priority over Supervisor directive):';

  static final RegExp _controlRe = RegExp(
    r'^\s*(stop|pause|resume|abort|cancel|skip(?:\s+t\d+)?)\s*(?:now|please|goal|autopilot)?\s*[.!]?\s*$',
    caseSensitive: false,
  );

  static final RegExp _scopeRe = RegExp(
    r'\b(also add|add a|add support|remove|delete the feature|drop |instead of|change requirement|new requirement|actually use|rename the feature|include a|don.?t build|do not build)\b',
    caseSensitive: false,
  );

  InboxMessageClass classify(
    String message, {
    List<GoalTask> activeTasks = const [],
  }) {
    final trimmed = message.trim();
    if (trimmed.isEmpty) return InboxMessageClass.info;

    // 1. Immediate control commands.
    if (_controlRe.hasMatch(trimmed)) {
      return InboxMessageClass.control;
    }

    // 2. Mentions a currently running task's locked files, title, or verify cmd.
    final lower = trimmed.toLowerCase();
    for (final task in activeTasks) {
      if (lower.contains(task.id.toLowerCase())) {
        return InboxMessageClass.currentTask;
      }
      for (final file in task.lockedFiles) {
        final baseName = file.split(RegExp(r'[/\\]')).last.toLowerCase();
        if (baseName.isNotEmpty && lower.contains(baseName)) {
          return InboxMessageClass.currentTask;
        }
        final stem = baseName.contains('.')
            ? baseName.substring(0, baseName.lastIndexOf('.'))
            : baseName;
        if (stem.length >= 4 && lower.contains(stem)) {
          return InboxMessageClass.currentTask;
        }
      }
      if (task.verifyCmd != null && task.verifyCmd!.trim().isNotEmpty) {
        final cmdHead = task.verifyCmd!.trim().split(RegExp(r'\s+')).first.toLowerCase();
        if (cmdHead.length >= 3 && lower.contains(cmdHead)) {
          return InboxMessageClass.currentTask;
        }
      }
    }

    // 3. Scope changes (triggers Supervisor revise_plan).
    if (_scopeRe.hasMatch(trimmed)) {
      return InboxMessageClass.scope;
    }

    // 4. General info -> goal journal.
    return InboxMessageClass.info;
  }

  /// Extracts the control verb (`stop`, `pause`, `resume`, `skip`).
  String extractControlVerb(String message) {
    final m = _controlRe.firstMatch(message.trim());
    if (m == null) return '';
    return m.group(1)!.toLowerCase().split(RegExp(r'\s+')).first;
  }

  /// Wraps a `current_task` message with the normative priority prefix.
  static String formatWorkerInjection(String message) =>
      '$userPriorityPrefix ${message.trim()}';
}
