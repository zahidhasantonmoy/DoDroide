import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../core/security/redactor.dart';

enum CiCheckStatus { queued, inProgress, passed, failed }

@immutable
class CiCheckRun {
  const CiCheckRun({
    required this.id,
    required this.name,
    required this.status,
    this.durationLabel = '',
    this.redactedLogTail,
  });

  final int id;
  final String name;
  final CiCheckStatus status;
  final String durationLabel;
  final String? redactedLogTail;
}

@immutable
class CiRepairTaskDraft {
  const CiRepairTaskDraft({
    required this.checkName,
    required this.redactedLogTail,
    required this.isAutoFix,
    required this.createdAt,
  });

  final String checkName;
  final String redactedLogTail;
  final bool isAutoFix;
  final DateTime createdAt;
}

/// Polls GitHub Actions Checks API (30s interval, max 30 min, 429-safe)
/// and produces redacted repair task drafts (Feature I).
class CiRoundTripService {
  CiRoundTripService({
    http.Client? client,
    Redactor? redactor,
    this.autoFixEnabled = false,
    this.pollInterval = const Duration(seconds: 30),
    this.maxPollDuration = const Duration(minutes: 30),
  }) : _http = client ?? http.Client(),
       _redactor = redactor ?? Redactor();

  final http.Client _http;
  final Redactor _redactor;
  bool autoFixEnabled;
  final Duration pollInterval;
  final Duration maxPollDuration;

  bool _pausedForRateLimit = false;
  int _autoFixCount = 0;

  bool get isPausedForRateLimit => _pausedForRateLimit;
  int get autoFixCount => _autoFixCount;

  /// Fetches check runs for [ref] and returns `null` when paused by HTTP 429.
  Future<List<CiCheckRun>?> fetchChecks({
    required String token,
    required String owner,
    required String repo,
    required String ref,
  }) async {
    final uri = Uri.parse(
      'https://api.github.com/repos/$owner/$repo/commits/$ref/check-runs',
    );
    final resp = await _http.get(
      uri,
      headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
      },
    );
    if (resp.statusCode == 429) {
      _pausedForRateLimit = true;
      return null;
    }
    if (resp.statusCode != 200) {
      throw StateError('GitHub Checks API HTTP ${resp.statusCode}');
    }
    _pausedForRateLimit = false;
    final map = jsonDecode(resp.body) as Map<String, dynamic>;
    final runs = (map['check_runs'] as List? ?? const []);
    return runs.whereType<Map>().map((raw) {
      final m = Map<String, dynamic>.from(raw);
      final statusStr = (m['status'] as String?) ?? '';
      final conclusion = (m['conclusion'] as String?) ?? '';
      final st = statusStr != 'completed'
          ? (statusStr == 'in_progress'
                ? CiCheckStatus.inProgress
                : CiCheckStatus.queued)
          : (conclusion == 'success'
                ? CiCheckStatus.passed
                : CiCheckStatus.failed);
      return CiCheckRun(
        id: (m['id'] as num?)?.toInt() ?? 0,
        name: (m['name'] as String?) ?? 'check',
        status: st,
        durationLabel: (m['duration_label'] as String?) ?? '',
      );
    }).toList();
  }

  /// Trims job log to the last 200 lines and redacts all secrets.
  String sanitizeLogTail(String rawLog, {int maxLines = 200}) {
    final lines = rawLog.split('\n');
    final tail = lines.length > maxLines
        ? lines.sublist(lines.length - maxLines)
        : lines;
    return _redactor.redact(tail.join('\n'));
  }

  /// Creates a repair task draft with redacted log evidence.
  CiRepairTaskDraft buildRepairTask({
    required String checkName,
    required String rawLog,
    bool autoTriggered = false,
  }) {
    if (autoTriggered) _autoFixCount++;
    return CiRepairTaskDraft(
      checkName: checkName,
      redactedLogTail: sanitizeLogTail(rawLog),
      isAutoFix: autoTriggered,
      createdAt: DateTime.now(),
    );
  }

  void resumeAfterNextPush() {
    _pausedForRateLimit = false;
  }

  static bool allPassed(List<CiCheckRun> runs) =>
      runs.isNotEmpty && runs.every((r) => r.status == CiCheckStatus.passed);
}
