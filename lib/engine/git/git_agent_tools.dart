import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../core/security/secret_guard.dart';
import '../goal/goal_models.dart';
import '../security/guard_service.dart';

@immutable
class GitHubPullRequest {
  const GitHubPullRequest({
    required this.number,
    required this.title,
    required this.body,
    required this.state,
    required this.headBranch,
    required this.baseBranch,
    this.ciStatus = 'pending',
    this.filesChanged = 0,
    this.additions = 0,
    this.deletions = 0,
    this.commentsCount = 0,
  });

  final int number;
  final String title;
  final String body;
  final String state; // open | closed | merged
  final String headBranch;
  final String baseBranch;
  final String ciStatus; // pending | success | failure
  final int filesChanged;
  final int additions;
  final int deletions;
  final int commentsCount;
}

@immutable
class DeviceFlowCode {
  const DeviceFlowCode({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUri,
    required this.intervalSec,
  });

  final String deviceCode;
  final String userCode;
  final String verificationUri;
  final int intervalSec;
}

/// Guarded agent-facing git tools & GitHub Device Flow / PR service (§13).
class GitAgentTools {
  GitAgentTools({
    GuardService? guardService,
    SecretGuard? secretGuard,
    http.Client? httpClient,
  }) : _guard = guardService ?? GuardService(),
       _secretGuard = secretGuard ?? SecretGuard(),
       _http = httpClient ?? http.Client();

  final GuardService _guard;
  final SecretGuard _secretGuard;
  final http.Client _http;

  /// Evaluates `git_push` against [GuardService]:
  /// - `git push --force` -> Destructive (typed DELETE)
  /// - push to `main`/`master`/protected -> Destructive (typed DELETE)
  /// - push to `goal/*` -> Tier-1 allowlisted under Unattended Mode
  GuardEvaluation evaluatePush({
    required String branch,
    bool force = false,
    GuardOrigin origin = GuardOrigin.autopilot,
    UnattendedConfig unattended = const UnattendedConfig(),
  }) {
    final cmd = force ? 'git push --force origin $branch' : 'git push origin $branch';
    final isProtected = branch == 'main' ||
        branch == 'master' ||
        branch == 'production' ||
        branch == 'release';
    if (force || isProtected) {
      return GuardEvaluation(
        level: GuardLevel.destructive,
        command: cmd,
        origin: origin,
        ruleMatched: force ? 'destructive_push_force' : 'destructive_push_protected',
        reason: force
            ? 'Force push requires typed DELETE confirmation.'
            : 'Push to protected branch "$branch" requires typed DELETE confirmation.',
        riskScore: 95,
        requiresTypedConfirmation: true,
      );
    }

    if (branch.startsWith('goal/') && origin == GuardOrigin.autopilot) {
      final canAuto = unattended.isActive() &&
          unattended.allowlist.any((p) => p.contains('goal/*'));
      return GuardEvaluation(
        level: canAuto ? GuardLevel.safe : GuardLevel.dangerous,
        command: cmd,
        origin: origin,
        ruleMatched: 'tier1_goal_branch_push',
        reason: canAuto
            ? 'Allowed Tier-1 push to goal/* branch under Unattended Mode.'
            : 'Push to goal/* requires approval when Unattended is off.',
        riskScore: 30,
        autoApproved: canAuto,
      );
    }

    return _guard.evaluate(
      command: cmd,
      origin: origin,
      unattendedConfig: unattended,
    );
  }

  /// Scans PR body with [SecretGuard] before submitting to GitHub API (§13).
  ({String sanitizedBody, int redactedCount}) sanitizePrBody(String body) {
    final hits = _secretGuard.scan(body);
    return (
      sanitizedBody: _secretGuard.redact(body),
      redactedCount: hits.length,
    );
  }

  /// Initiates GitHub OAuth Device Flow (`POST /login/device/code`) (§13).
  Future<DeviceFlowCode> startDeviceFlow({
    required String clientId,
    String scope = 'repo read:org',
  }) async {
    final resp = await _http.post(
      Uri.parse('https://github.com/login/device/code'),
      headers: const {'Accept': 'application/json'},
      body: {'client_id': clientId, 'scope': scope},
    );
    if (resp.statusCode != 200) {
      throw StateError('GitHub device flow failed (${resp.statusCode})');
    }
    final map = jsonDecode(resp.body) as Map<String, dynamic>;
    return DeviceFlowCode(
      deviceCode: (map['device_code'] as String?) ?? '',
      userCode: (map['user_code'] as String?) ?? '',
      verificationUri:
          (map['verification_uri'] as String?) ?? 'https://github.com/login/device',
      intervalSec: (map['interval'] as num?)?.toInt() ?? 5,
    );
  }

  void dispose() => _http.close();
}
