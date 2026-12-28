import 'package:flutter/foundation.dart';

@immutable
class InlineEditEntry {
  const InlineEditEntry({
    required this.id,
    required this.filePath,
    required this.instruction,
    required this.originalSelection,
    required this.replacement,
    required this.createdAt,
  });

  final String id;
  final String filePath;
  final String instruction;
  final String originalSelection;
  final String replacement;
  final DateTime createdAt;
}

typedef InlineEditLlmFn = Future<String> Function({
  required String filePath,
  required String selection,
  required String instruction,
  required String enclosingContext,
});

/// **Inline Edit** (select → describe → in-place diff) service (§8).
///
/// Uses `task_route: inline_edit`, keeps last 5 accepted edits per file for
/// one-tap revert via checkpoints, and accepts Bangla/Banglish instructions.
class InlineEditService {
  InlineEditService({required this.llmCall, this.maxHistoryPerFile = 5});

  final InlineEditLlmFn llmCall;
  final int maxHistoryPerFile;
  final Map<String, List<InlineEditEntry>> _historyByFile = {};
  int _seq = 0;

  List<InlineEditEntry> historyFor(String filePath) =>
      List.unmodifiable(_historyByFile[filePath] ?? const []);

  Future<InlineEditEntry> generate({
    required String filePath,
    required String selection,
    required String instruction,
    String enclosingContext = '',
  }) async {
    final replacement = await llmCall(
      filePath: filePath,
      selection: selection,
      instruction: instruction,
      enclosingContext: enclosingContext,
    );
    _seq++;
    return InlineEditEntry(
      id: 'ie_$_seq',
      filePath: filePath,
      instruction: instruction,
      originalSelection: selection,
      replacement: replacement,
      createdAt: DateTime.now(),
    );
  }

  /// Records an accepted inline edit (bounded to last 5 per file).
  void recordAccepted(InlineEditEntry entry) {
    final list = _historyByFile.putIfAbsent(entry.filePath, () => []);
    list.insert(0, entry);
    if (list.length > maxHistoryPerFile) {
      list.removeRange(maxHistoryPerFile, list.length);
    }
  }
}
