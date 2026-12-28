import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class RedactionExportAbortedException implements Exception {
  const RedactionExportAbortedException(this.cause);
  final Object cause;
  @override
  String toString() => 'RedactionExportAbortedException: export aborted (fail-closed): $cause';
}

@immutable
class RedactionRule {
  const RedactionRule({
    required this.id,
    required this.type,
    required this.label,
    required this.pattern,
    this.enabled = true,
    this.hitsToday = 0,
  });

  final String id;
  final String type;
  final String label;
  final String pattern;
  final bool enabled;
  final int hitsToday;

  RedactionRule copyWith({bool? enabled, int? hitsToday, String? pattern}) =>
      RedactionRule(
        id: id,
        type: type,
        label: label,
        pattern: pattern ?? this.pattern,
        enabled: enabled ?? this.enabled,
        hitsToday: hitsToday ?? this.hitsToday,
      );
}

@immutable
class RedactionResult {
  const RedactionResult({
    required this.text,
    required this.hitCount,
    required this.matchedTypes,
  });

  final String text;
  final int hitCount;
  final List<String> matchedTypes;
}

/// Central Secrets **Redactor** service (Feature C).
///
/// Applied across logs, chat, notifications, Web Remote Live Mirror, exports,
/// LEARNINGS, crash logs, diagnostics, GuardService cards, and audit logs.
/// Masks matches as `██[REDACTED:<type>]██`.
class Redactor {
  Redactor({
    this.enabled = true,
    List<RedactionRule>? rules,
  }) : _rules = List<RedactionRule>.from(rules ?? defaultRules);

  static const List<RedactionRule> defaultRules = [
    RedactionRule(
      id: 'pem',
      type: 'pem_key',
      label: 'PEM private keys',
      pattern: r'-----BEGIN[^-]{0,48}PRIVATE KEY-----[\s\S]*?-----END[^-]{0,48}PRIVATE KEY-----',
    ),
    RedactionRule(
      id: 'ghp',
      type: 'github_token',
      label: 'ghp_ tokens',
      pattern: r'\bghp_[A-Za-z0-9]{12,}\b',
    ),
    RedactionRule(
      id: 'ghpat',
      type: 'github_pat',
      label: 'github_pat_ tokens',
      pattern: r'\bgithub_pat_[A-Za-z0-9_]{16,}\b',
    ),
    RedactionRule(
      id: 'sk_ant',
      type: 'anthropic_key',
      label: 'sk-ant- keys',
      pattern: r'\bsk-ant-[A-Za-z0-9_-]{12,}\b',
    ),
    RedactionRule(
      id: 'sk',
      type: 'api_key',
      label: 'sk- keys',
      pattern: r'\bsk-[A-Za-z0-9_-]{12,}\b',
    ),
    RedactionRule(
      id: 'aws',
      type: 'aws_key',
      label: 'AKIA keys',
      pattern: r'\bAKIA[0-9A-Z]{16}\b',
    ),
    RedactionRule(
      id: 'slack',
      type: 'slack_token',
      label: 'xoxb / xoxp tokens',
      pattern: r'\bxox[bp]-[A-Za-z0-9-]{10,}\b',
    ),
    RedactionRule(
      id: 'bearer',
      type: 'bearer_token',
      label: 'Bearer headers',
      pattern: r'Bearer\s+[A-Za-z0-9._\-]{12,}',
    ),
    RedactionRule(
      id: 'jwt',
      type: 'jwt',
      label: 'JWTs (eyJ…)',
      pattern: r'\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{8,}\b',
    ),
    RedactionRule(
      id: 'password',
      type: 'password',
      label: 'password lines',
      pattern: r'(password\s*[:=]\s*)[^\s,;]+',
    ),
  ];

  bool enabled;
  final List<RedactionRule> _rules;
  bool forceErrorForTesting = false;

  List<RedactionRule> get rules => List.unmodifiable(_rules);

  void addRule(RedactionRule rule) => _rules.add(rule);

  void updateRule(String id, {bool? enabled, String? pattern}) {
    final idx = _rules.indexWhere((r) => r.id == id);
    if (idx >= 0) {
      _rules[idx] = _rules[idx].copyWith(enabled: enabled, pattern: pattern);
    }
  }

  /// Redacts secrets in [input] and updates per-pattern hit counters.
  RedactionResult redactDetailed(String input) {
    if (forceErrorForTesting) {
      throw StateError('Simulated redactor failure');
    }
    if (!enabled || input.isEmpty) {
      return RedactionResult(text: input, hitCount: 0, matchedTypes: const []);
    }
    var out = input;
    var totalHits = 0;
    final types = <String>{};

    for (var i = 0; i < _rules.length; i++) {
      final rule = _rules[i];
      if (!rule.enabled) continue;
      final rx = RegExp(rule.pattern, caseSensitive: rule.id != 'password');
      var ruleHits = 0;
      out = out.replaceAllMapped(rx, (m) {
        ruleHits++;
        types.add(rule.type);
        if (rule.id == 'password' && m.groupCount >= 1 && m.group(1) != null) {
          return '${m.group(1)}██[REDACTED:${rule.type}]██';
        }
        return '██[REDACTED:${rule.type}]██';
      });
      if (ruleHits > 0) {
        totalHits += ruleHits;
        _rules[i] = rule.copyWith(hitsToday: rule.hitsToday + ruleHits);
      }
    }

    return RedactionResult(
      text: out,
      hitCount: totalHits,
      matchedTypes: types.toList(),
    );
  }

  String redact(String input) => redactDetailed(input).text;

  /// **Fail-closed** export redaction: if the redactor fails for any reason,
  /// throws [RedactionExportAbortedException] so unredacted exports NEVER leave.
  String redactOrThrowForExport(String input) {
    try {
      return redactDetailed(input).text;
    } catch (e) {
      throw RedactionExportAbortedException(e);
    }
  }
}

class RedactorController extends Notifier<Redactor> {
  @override
  Redactor build() => Redactor();

  void setEnabled(bool value) {
    final next = Redactor(enabled: value, rules: state.rules);
    state = next;
  }

  void toggleRule(String id, bool enabled) {
    state.updateRule(id, enabled: enabled);
    state = Redactor(enabled: state.enabled, rules: state.rules);
  }

  void addCustomPattern({required String label, required String type, required String pattern}) {
    state.addRule(
      RedactionRule(
        id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
        type: type.trim().isEmpty ? 'custom' : type.trim(),
        label: label.trim().isEmpty ? 'Custom pattern' : label.trim(),
        pattern: pattern,
      ),
    );
    state = Redactor(enabled: state.enabled, rules: state.rules);
  }
}

final redactorProvider = NotifierProvider<RedactorController, Redactor>(
  RedactorController.new,
);
