import 'dart:async';
import 'package:flutter/foundation.dart';

enum AutocompleteSource { local, cloud, off }

@immutable
class GhostSuggestion {
  const GhostSuggestion({
    required this.text,
    required this.source,
    required this.latencyMs,
    required this.cursorOffset,
  });

  final String text;
  final AutocompleteSource source;
  final int latencyMs;
  final int cursorOffset;
}

typedef FimCompletionFn = Future<String> Function({
  required String prefix,
  required String suffix,
  required String language,
  required bool Function() isCancelled,
});

/// **Tab Autocomplete** (FIM **ghost text**) engine (§7).
///
/// - 300 ms idle debounce before requesting completion.
/// - Sends prefix (capped to ~2k context budget) + 200-char suffix via
///   `task_route: autocomplete`.
/// - Strict `< 400 ms` latency budget — late responses are dropped silently.
/// - One request in flight; any new keystroke cancels the previous.
/// - Never auto-applies (`Tab` accepts, `Esc` dismisses).
class FimAutocompleteService {
  FimAutocompleteService({
    required this.completer,
    this.debounce = const Duration(milliseconds: 300),
    this.latencyBudget = const Duration(milliseconds: 400),
    this.maxSuffixChars = 200,
    this.maxPrefixChars = 6000,
    this.source = AutocompleteSource.local,
  });

  final FimCompletionFn completer;
  final Duration debounce;
  final Duration latencyBudget;
  final int maxSuffixChars;
  final int maxPrefixChars;
  AutocompleteSource source;

  int _requestId = 0;

  String get headerChipLabel => switch (source) {
    AutocompleteSource.local => 'AI complete: local',
    AutocompleteSource.cloud => 'AI complete: cloud',
    AutocompleteSource.off => 'AI complete: off',
  };

  void cancelInFlight() => _requestId++;

  /// Requests ghost text immediately (callers debounce 300 ms on keystrokes).
  /// Returns `null` if disabled, cancelled, empty, or slower than `latencyBudget`.
  Future<GhostSuggestion?> requestCompletion({
    required String fullText,
    required int cursorOffset,
    required String language,
  }) async {
    if (source == AutocompleteSource.off) return null;
    final myId = ++_requestId;
    final safeCursor = cursorOffset.clamp(0, fullText.length);
    final rawPrefix = fullText.substring(0, safeCursor);
    final prefix = rawPrefix.length > maxPrefixChars
        ? rawPrefix.substring(rawPrefix.length - maxPrefixChars)
        : rawPrefix;
    final rawSuffix = fullText.substring(safeCursor);
    final suffix = rawSuffix.length > maxSuffixChars
        ? rawSuffix.substring(0, maxSuffixChars)
        : rawSuffix;

    final started = DateTime.now();
    try {
      final suggestion = await completer(
        prefix: prefix,
        suffix: suffix,
        language: language,
        isCancelled: () => myId != _requestId,
      ).timeout(latencyBudget);

      final latencyMs = DateTime.now().difference(started).inMilliseconds;
      if (myId != _requestId) return null;
      if (latencyMs > latencyBudget.inMilliseconds) return null;
      if (suggestion.trim().isEmpty) return null;

      return GhostSuggestion(
        text: suggestion,
        source: source,
        latencyMs: latencyMs,
        cursorOffset: safeCursor,
      );
    } catch (_) {
      return null;
    }
  }
}
