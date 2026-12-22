import 'dart:convert';
import 'llm_router.dart';

/// Parses fallback tool calls emitted by free-tier models that don't always
/// populate OpenAI native `tool_calls` (supports `<tool_call>...</tool_call>`
/// and fenced ```` ```tool_call ```` / ```` ```json ```` blocks).
class ToolCallParser {
  const ToolCallParser._();

  static final RegExp _xmlTagRe = RegExp(
    r'<tool_call>\s*([\s\S]*?)\s*</tool_call>',
    caseSensitive: false,
  );

  static final RegExp _fencedToolRe = RegExp(
    r'```(?:tool_call|json)\s*\n([\s\S]*?)\n```',
    caseSensitive: false,
  );

  static ({List<LlmToolCall> calls, String cleanedText}) extractFromText(
    String content,
  ) {
    final calls = <LlmToolCall>[];
    var cleaned = content;

    void tryAddJson(String raw, String fullMatch) {
      final repaired = repairJson(raw);
      try {
        final decoded = jsonDecode(repaired);
        if (decoded is Map<String, dynamic>) {
          final name = (decoded['name'] ?? decoded['tool'])?.toString().trim();
          final rawArgs =
              decoded['arguments'] ?? decoded['args'] ?? decoded['parameters'];
          if (name != null && name.isNotEmpty && rawArgs != null) {
            final argsJson = rawArgs is String
                ? repairJson(rawArgs)
                : jsonEncode(rawArgs);
            calls.add(
              LlmToolCall(
                id: 'fb_call_${calls.length + 1}',
                name: name,
                argumentsJson: argsJson,
              ),
            );
            cleaned = cleaned.replaceFirst(fullMatch, '').trim();
          }
        }
      } catch (_) {
        // Not a valid tool call JSON block — leave content intact.
      }
    }

    for (final m in _xmlTagRe.allMatches(content)) {
      tryAddJson(m.group(1)!, m.group(0)!);
    }

    if (calls.isEmpty) {
      for (final m in _fencedToolRe.allMatches(content)) {
        tryAddJson(m.group(1)!, m.group(0)!);
      }
    }

    return (calls: calls, cleanedText: cleaned);
  }

  /// Resiliently fixes minor JSON quirks emitted by smaller coding models
  /// (e.g., trailing commas before `}` or `]`, BOM, smart quotes).
  static String repairJson(String raw) {
    return raw
        .replaceAll('\uFEFF', '')
        .replaceAll('“', '"')
        .replaceAll('”', '"')
        .replaceAllMapped(RegExp(r',\s*([}\]])'), (m) => m.group(1)!)
        .trim();
  }
}
