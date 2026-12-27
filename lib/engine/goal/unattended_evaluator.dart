import '../../core/security/secret_guard.dart';
import 'goal_models.dart';

/// Decision returned by [UnattendedEvaluator] for a guarded action (§9).
class UnattendedDecision {
  const UnattendedDecision({
    required this.tier,
    required this.riskScore,
    required this.autoApproved,
    required this.ruleMatched,
    required this.reason,
  });

  final ApprovalTier tier;
  final int riskScore;
  final bool autoApproved;
  final String ruleMatched;
  final String reason;
}

/// Evaluates actions under Unattended Mode's 3-tier safety policy (§9).
///
/// - **Tier 0** (always auto): reads, searches, project-internal edits,
///   tests/builds/linters, `git commit` (never push), package metadata queries.
/// - **Tier 1** (auto only while Unattended ON & within optional `until`):
///   matches editable allowlist AND `riskScore <= riskThreshold` (default 40).
/// - **Tier 2** (hard stops — NEVER auto-approved, even with Unattended ON):
///   `rm -rf`/delete outside project, push to `main`/`master`/protected branches,
///   SecretGuard hit, credential/key/token ops, disabling security guards,
///   system package installs, sending data outside device.
class UnattendedEvaluator {
  UnattendedEvaluator({SecretGuard? secretGuard})
    : secretGuard = secretGuard ?? SecretGuard();

  final SecretGuard secretGuard;

  static final List<(String, RegExp)> _tier2CommandPatterns = [
    (
      'tier2_rm_outside_project',
      RegExp(
        r'\brm\s+(-[a-zA-Z]*[rf][a-zA-Z]*\s+)+(/|~|\$HOME|\.\./)',
        caseSensitive: false,
      ),
    ),
    (
      'tier2_push_protected_branch',
      RegExp(
        r'\bgit\s+push\b.*\b(main|master|production|release)\b',
        caseSensitive: false,
      ),
    ),
    (
      'tier2_push_force',
      RegExp(r'\bgit\s+push\s+(-f|--force)\b', caseSensitive: false),
    ),
    (
      'tier2_credential_ops',
      RegExp(
        r'(\.ssh/|\.gnupg/|credentials|id_rsa|api[_-]?key|keystore|secret[_-]?key|token)',
        caseSensitive: false,
      ),
    ),
    (
      'tier2_disable_security',
      RegExp(
        r'(setenforce\s+0|chmod\s+777|verify\s*=\s*false|disable.*guard|disable.*security|--no-verify)',
        caseSensitive: false,
      ),
    ),
    (
      'tier2_system_pkg_install',
      RegExp(
        r'\b(apt|apt-get|yum|dnf|pacman|brew|pkg)\s+install\b|\bsudo\b',
        caseSensitive: false,
      ),
    ),
    (
      'tier2_data_exfiltration',
      RegExp(
        r'\b(curl|wget|nc|netcat|scp|rsync)\b.*(-d|--data|-F|--upload-file|@)',
        caseSensitive: false,
      ),
    ),
    (
      'tier2_destructive_disk',
      RegExp(r'\b(mkfs|dd\s+if=|format\s+[a-z]:)\b', caseSensitive: false),
    ),
  ];

  static final Set<String> _tier0Tools = {
    'read_file',
    'list_dir',
    'search_files',
    'get_outline',
    'web_search',
    'web_fetch',
    'browser_open',
    'browser_snapshot',
    'browser_scroll',
    'browser_extract',
    'write_file',
    'edit_file',
  };

  static final RegExp _tier0Commands = RegExp(
    r'^\s*(git\s+(status|diff|log|branch|show|add|commit)\b|ls\b|cat\b|grep\b|find\b|flutter\s+(test|analyze)\b|dart\s+(test|analyze)\b|./gradlew\s+test\b|npm\s+test\b|pytest\b)',
    caseSensitive: false,
  );

  /// Evaluates a tool action against [config].
  UnattendedDecision evaluate({
    required String toolName,
    required String commandOrPath,
    required UnattendedConfig config,
    String? diffText,
    bool isOutsideProject = false,
    DateTime? now,
  }) {
    final trimmed = commandOrPath.trim();

    // 1. Tier-2 Hard Stops — NEVER auto-approved under any circumstance.
    if (diffText != null && diffText.isNotEmpty) {
      final hits = secretGuard.scan(diffText);
      if (hits.isNotEmpty) {
        return UnattendedDecision(
          tier: ApprovalTier.tier2HardStop,
          riskScore: 98,
          autoApproved: false,
          ruleMatched: 'tier2_secret_guard',
          reason:
              'SecretGuard detected potential secret: ${hits.map((h) => h.label).toSet().join(', ')}',
        );
      }
    }

    if (isOutsideProject &&
        (toolName == 'write_file' ||
            toolName == 'edit_file' ||
            toolName == 'delete_file' ||
            toolName == 'run_command')) {
      return const UnattendedDecision(
        tier: ApprovalTier.tier2HardStop,
        riskScore: 95,
        autoApproved: false,
        ruleMatched: 'tier2_outside_project',
        reason: 'Action targets a path outside the project root.',
      );
    }

    if (toolName == 'run_command') {
      for (final (ruleName, re) in _tier2CommandPatterns) {
        if (re.hasMatch(trimmed)) {
          return UnattendedDecision(
            tier: ApprovalTier.tier2HardStop,
            riskScore: 92,
            autoApproved: false,
            ruleMatched: ruleName,
            reason: 'Hard stop rule triggered: $ruleName',
          );
        }
      }
    }

    // 2. Tier-0 — always auto-approved (safe reads, internal edits, tests, git commit).
    if (_tier0Tools.contains(toolName) && !isOutsideProject) {
      return const UnattendedDecision(
        tier: ApprovalTier.tier0Auto,
        riskScore: 5,
        autoApproved: true,
        ruleMatched: 'tier0_project_tool',
        reason: 'Safe project-internal tool.',
      );
    }
    if (toolName == 'run_command' &&
        !_hasChaining(trimmed) &&
        _tier0Commands.hasMatch(trimmed)) {
      return const UnattendedDecision(
        tier: ApprovalTier.tier0Auto,
        riskScore: 10,
        autoApproved: true,
        ruleMatched: 'tier0_safe_command',
        reason: 'Safe read/test/commit command.',
      );
    }

    // 3. Tier-1 — auto-approved only when Unattended Mode is active, pattern
    // matches allowlist, and deterministic riskScore <= riskThreshold.
    final risk = computeRiskScore(toolName, trimmed, isOutsideProject);
    final matchedRule = _matchAllowlist(trimmed, config.allowlist);
    final active = config.isActive(now);

    if (active && matchedRule != null && risk <= config.riskThreshold) {
      return UnattendedDecision(
        tier: ApprovalTier.tier1Allowlisted,
        riskScore: risk,
        autoApproved: true,
        ruleMatched: 'allowlist:$matchedRule',
        reason: 'Matched allowlist "$matchedRule" (risk $risk <= ${config.riskThreshold}).',
      );
    }

    final why = !active
        ? 'Unattended Mode is off or expired.'
        : matchedRule == null
        ? 'Command is not in the Unattended allowlist.'
        : 'Risk score $risk exceeds threshold ${config.riskThreshold}.';
    return UnattendedDecision(
      tier: ApprovalTier.tier1Allowlisted,
      riskScore: risk,
      autoApproved: false,
      ruleMatched: matchedRule != null ? 'allowlist:$matchedRule' : 'none',
      reason: why,
    );
  }

  /// Deterministic 0–100 risk score heuristic (§9).
  int computeRiskScore(
    String toolName,
    String commandOrPath,
    bool isOutsideProject,
  ) {
    var score = 15;
    if (isOutsideProject) score += 60;
    final lower = commandOrPath.toLowerCase();
    if (lower.contains('rm ') || lower.contains('delete')) score += 25;
    if (lower.contains('curl ') ||
        lower.contains('wget ') ||
        lower.contains('pip install') ||
        lower.contains('npm install')) {
      score += 20;
    }
    if (lower.contains('git push')) score += 20;
    if (lower.contains('./gradlew') || lower.contains('./mvnw')) score += 10;
    if (_hasChaining(commandOrPath)) score += 25;
    if (toolName == 'run_command' && lower.contains('chmod')) score += 25;
    return score.clamp(0, 100);
  }

  /// Converts a concrete command into a safe Tier-1 prefix pattern for
  /// `"Approve all similar this goal"`.
  static String suggestSimilarPattern(String command) {
    final parts = command.trim().split(RegExp(r'\s+'));
    if (parts.length <= 1) return command.trim();
    return '${parts.first} *';
  }

  String? _matchAllowlist(String command, List<String> allowlist) {
    if (_hasChaining(command)) return null;
    for (final pattern in allowlist) {
      final p = pattern.trim();
      if (p.isEmpty) continue;
      final regexStr =
          '^${RegExp.escape(p).replaceAll(r'\*', '.*')}\$';
      if (RegExp(regexStr, caseSensitive: false).hasMatch(command)) {
        return p;
      }
    }
    return null;
  }

  bool _hasChaining(String command) =>
      command.contains('&&') ||
      command.contains('||') ||
      command.contains(';') ||
      command.contains('|');
}
