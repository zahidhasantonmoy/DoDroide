import 'package:flutter/foundation.dart';
import '../../core/security/secret_guard.dart';
import '../goal/goal_models.dart';
import '../goal/unattended_evaluator.dart';

/// Confirmation severity returned by [GuardService] (§F).
enum GuardLevel {
  safe,
  dangerous, // Amber card: Approve / Deny + optional "Always allow exact command"
  destructive, // Red card: NEVER allowlistable; requires typed "DELETE"
}

/// Origin entry point audited with every GuardService decision.
enum GuardOrigin {
  chat,
  agentTool,
  autopilot,
  phoneTerminal,
  terminalBridge,
  voice,
  commandChannel,
}

@immutable
class GuardEvaluation {
  const GuardEvaluation({
    required this.level,
    required this.command,
    required this.origin,
    required this.ruleMatched,
    required this.reason,
    required this.riskScore,
    this.requiresTypedConfirmation = false,
    this.typedKeyword = 'DELETE',
    this.autoApproved = false,
    this.voiceTranscript,
  });

  final GuardLevel level;
  final String command;
  final GuardOrigin origin;
  final String ruleMatched;
  final String reason;
  final int riskScore;
  final bool requiresTypedConfirmation;
  final String typedKeyword;
  final bool autoApproved;
  final String? voiceTranscript;

  bool get needsConfirmation => !autoApproved && level != GuardLevel.safe;

  Map<String, dynamic> toJson({String originDevice = 'phone', String sessionId = ''}) => {
    'level': level.name,
    'command': command,
    'origin': origin.name,
    'origin_device': originDevice,
    'session': sessionId,
    'rule_matched': ruleMatched,
    'reason': reason,
    'risk_score': riskScore,
    'requires_typed_confirmation': requiresTypedConfirmation,
    'typed_keyword': typedKeyword,
    'auto_approved': autoApproved,
    if (voiceTranscript != null) 'voice_transcript': voiceTranscript,
  };
}

/// Unified command & action guard used across ALL 6 entry points (§F):
/// interactive chat, agent tools, Autopilot, phone terminal, Terminal Bridge,
/// and voice-originated commands.
class GuardService {
  GuardService({
    UnattendedEvaluator? unattendedEvaluator,
    SecretGuard? secretGuard,
    List<String>? dangerousPatterns,
  }) : _unattended = unattendedEvaluator ?? UnattendedEvaluator(secretGuard: secretGuard),
       _secretGuard = secretGuard ?? SecretGuard(),
       dangerousPatterns = List<String>.from(
         dangerousPatterns ?? defaultDangerousPatterns,
       );

  final UnattendedEvaluator _unattended;
  final SecretGuard _secretGuard;
  final List<String> dangerousPatterns;

  /// Exact-command session/goal allowlist (applies ONLY to [GuardLevel.dangerous],
  /// NEVER to [GuardLevel.destructive]).
  final Set<String> _sessionExactAllowlist = {};

  static const List<String> defaultDangerousPatterns = [
    'rm -rf',
    'mkfs',
    'dd if=',
    'git push --force',
    'git push -f',
    'git reset --hard',
    'git branch -D',
    'DROP TABLE',
    'TRUNCATE',
    'chmod -R 777',
    'curl | sh',
    'sudo ',
    'apt remove',
    'npm uninstall',
    'pip uninstall',
    'gradle clean',
    'node_modules',
  ];

  static final List<(String, RegExp)> _destructiveRegexes = [
    (
      'destructive_rm_outside_project',
      RegExp(
        r'\brm\s+(-[a-zA-Z]*[rf][a-zA-Z]*\s+)+(/|~|\$HOME|\.\./)',
        caseSensitive: false,
      ),
    ),
    (
      'destructive_disk_format',
      RegExp(r'\b(mkfs|dd\s+if=|format\s+[a-z]:)\b', caseSensitive: false),
    ),
    (
      'destructive_force_push_protected',
      RegExp(
        r'\bgit\s+push\b.*(-f|--force)\b.*\b(main|master|production|release)\b|\bgit\s+push\b.*\b(main|master|production|release)\b.*(-f|--force)\b',
        caseSensitive: false,
      ),
    ),
    (
      'destructive_credential_ops',
      RegExp(
        r'(\.ssh/|\.gnupg/|id_rsa|api[_-]?key|keystore|secret[_-]?key)',
        caseSensitive: false,
      ),
    ),
  ];

  static final RegExp _curlPipeShRe = RegExp(
    r'\b(curl|wget)\b.*\|\s*(sh|bash|zsh)\b',
    caseSensitive: false,
  );

  /// Evaluates [command] from [origin].
  GuardEvaluation evaluate({
    required String command,
    required GuardOrigin origin,
    UnattendedConfig unattendedConfig = const UnattendedConfig(),
    String? diffText,
    bool isOutsideProject = false,
    String? voiceTranscript,
  }) {
    final trimmed = command.trim();

    // 1. SecretGuard hit in diff -> Destructive (typed DELETE, never allowlistable).
    if (diffText != null && _secretGuard.scan(diffText).isNotEmpty) {
      return GuardEvaluation(
        level: GuardLevel.destructive,
        command: trimmed,
        origin: origin,
        ruleMatched: 'destructive_secret_in_diff',
        reason: 'SecretGuard detected potential credentials in diff.',
        riskScore: 98,
        requiresTypedConfirmation: true,
        voiceTranscript: voiceTranscript,
      );
    }

    // 2. Destructive set (red card, typed DELETE, NEVER allowlistable).
    if (isOutsideProject) {
      return GuardEvaluation(
        level: GuardLevel.destructive,
        command: trimmed,
        origin: origin,
        ruleMatched: 'destructive_outside_project',
        reason: 'Targets a path outside the active project root.',
        riskScore: 95,
        requiresTypedConfirmation: true,
        voiceTranscript: voiceTranscript,
      );
    }
    for (final (rule, re) in _destructiveRegexes) {
      if (re.hasMatch(trimmed)) {
        return GuardEvaluation(
          level: GuardLevel.destructive,
          command: trimmed,
          origin: origin,
          ruleMatched: rule,
          reason: 'Destructive hard stop ($rule). Type DELETE to confirm.',
          riskScore: 95,
          requiresTypedConfirmation: true,
          voiceTranscript: voiceTranscript,
        );
      }
    }

    // 3. Check dangerous patterns (amber card).
    if (_curlPipeShRe.hasMatch(trimmed)) {
      return _buildDangerous(
        trimmed,
        origin,
        'curl | sh',
        'Piping remote script directly into shell.',
        voiceTranscript,
      );
    }
    final lower = trimmed.toLowerCase();
    for (final pat in dangerousPatterns) {
      final p = pat.trim();
      if (p.isEmpty) continue;
      if (lower.contains(p.toLowerCase())) {
        if (_sessionExactAllowlist.contains(trimmed)) {
          return GuardEvaluation(
            level: GuardLevel.dangerous,
            command: trimmed,
            origin: origin,
            ruleMatched: 'session_exact_allowlist',
            reason: 'Allowed exact command for this session/goal.',
            riskScore: 55,
            autoApproved: true,
            voiceTranscript: voiceTranscript,
          );
        }
        return _buildDangerous(
          trimmed,
          origin,
          pat,
          'Matched dangerous command pattern "$pat".',
          voiceTranscript,
        );
      }
    }

    // 4. Autopilot also respects Unattended Tier-0/1/2 rules on top.
    if (origin == GuardOrigin.autopilot) {
      final u = _unattended.evaluate(
        toolName: 'run_command',
        commandOrPath: trimmed,
        config: unattendedConfig,
        diffText: diffText,
        isOutsideProject: isOutsideProject,
      );
      if (u.tier == ApprovalTier.tier2HardStop) {
        return GuardEvaluation(
          level: GuardLevel.destructive,
          command: trimmed,
          origin: origin,
          ruleMatched: u.ruleMatched,
          reason: u.reason,
          riskScore: u.riskScore,
          requiresTypedConfirmation: true,
          voiceTranscript: voiceTranscript,
        );
      }
      return GuardEvaluation(
        level: u.autoApproved ? GuardLevel.safe : GuardLevel.dangerous,
        command: trimmed,
        origin: origin,
        ruleMatched: u.ruleMatched,
        reason: u.reason,
        riskScore: u.riskScore,
        autoApproved: u.autoApproved,
        voiceTranscript: voiceTranscript,
      );
    }

    return GuardEvaluation(
      level: GuardLevel.safe,
      command: trimmed,
      origin: origin,
      ruleMatched: 'safe',
      reason: 'No dangerous or destructive patterns matched.',
      riskScore: 10,
      autoApproved: true,
      voiceTranscript: voiceTranscript,
    );
  }

  /// Records exact command approval for this session/goal ONLY if [level] is dangerous.
  bool allowExactForSession(String command, GuardLevel level) {
    if (level == GuardLevel.destructive) return false; // Never allowlistable!
    _sessionExactAllowlist.add(command.trim());
    return true;
  }

  void clearSessionAllowlist() => _sessionExactAllowlist.clear();

  /// Validates typed confirmation word (`DELETE`) for destructive actions.
  static bool isValidTypedConfirmation(String input, {String keyword = 'DELETE'}) =>
      input.trim() == keyword;

  GuardEvaluation _buildDangerous(
    String command,
    GuardOrigin origin,
    String rule,
    String reason,
    String? voiceTranscript,
  ) => GuardEvaluation(
    level: GuardLevel.dangerous,
    command: command,
    origin: origin,
    ruleMatched: 'dangerous:$rule',
    reason: reason,
    riskScore: 65,
    voiceTranscript: voiceTranscript,
  );
}
