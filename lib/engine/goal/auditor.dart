import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'goal_models.dart';

/// Structured audit/log entry rendered in the Goal Log Viewer (§10 & §16.9).
class GoalLogEntry {
  const GoalLogEntry({
    required this.ts,
    required this.source,
    required this.taskId,
    required this.summary,
    required this.detail,
    this.isError = false,
    this.isTruncated = false,
    this.isRetry = false,
  });

  final DateTime ts;
  final String source; // supervisor | verifier | W1 | W2 | api | audit
  final String taskId;
  final String summary;
  final String detail;
  final bool isError;
  final bool isTruncated;
  final bool isRetry;
}

/// Persists all Goal Mode structured logs under `logs/goals/<goal_id>/` (§10).
///
/// Enforces a 5 MB per-goal retention cap (oldest lines trimmed cleanly) and
/// provides one-call readers for the Log Viewer & Audit Review UI.
class Auditor {
  Auditor({
    required this.projectRootPath,
    this.maxGoalLogBytes = 5 * 1024 * 1024,
  });

  final String projectRootPath;
  final int maxGoalLogBytes;

  String goalLogDir(String goalId) =>
      p.join(projectRootPath, 'logs', 'goals', goalId);

  Future<void> _appendLine(String goalId, String fileName, String line) async {
    final dir = Directory(goalLogDir(goalId));
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, fileName));
    await file.writeAsString('$line\n', mode: FileMode.append, flush: true);
    await _enforceCap(file);
  }

  Future<void> logWorkerTool({
    required String goalId,
    required String workerId,
    required String taskId,
    required String command,
    required int exitCode,
    required int durationMs,
    String outputTail = '',
  }) async {
    final entry = jsonEncode({
      'ts': DateTime.now().toIso8601String(),
      'worker': workerId,
      'task_id': taskId,
      'command': command,
      'exit': exitCode,
      'duration_ms': durationMs,
      if (outputTail.isNotEmpty) 'output_tail': outputTail,
    });
    await _appendLine(
      goalId,
      'worker-${workerId.toLowerCase()}.log',
      entry,
    );
  }

  Future<void> logSupervisor({
    required String goalId,
    required String action,
    required String rawOutput,
    required bool ok,
  }) async {
    final entry = jsonEncode({
      'ts': DateTime.now().toIso8601String(),
      'action': action,
      'ok': ok,
      'raw': rawOutput,
    });
    await _appendLine(goalId, 'supervisor.jsonl', entry);
  }

  Future<void> logVerifier({
    required String goalId,
    required String action,
    required String rawOutput,
    required bool ok,
  }) async {
    final entry = jsonEncode({
      'ts': DateTime.now().toIso8601String(),
      'action': action,
      'ok': ok,
      'raw': rawOutput,
    });
    await _appendLine(goalId, 'verifier.jsonl', entry);
  }

  Future<void> logApiCall({
    required String goalId,
    required Map<String, dynamic> entry,
  }) async {
    final line = jsonEncode(entry);
    await _appendLine(goalId, 'api-calls.jsonl', line);

    // Also append to daily global usage log (`logs/usage.jsonl`).
    final globalDir = Directory(p.join(projectRootPath, 'logs'));
    await globalDir.create(recursive: true);
    final usageFile = File(p.join(globalDir.path, 'usage.jsonl'));
    await usageFile.writeAsString('$line\n', mode: FileMode.append);
  }

  Future<void> logAudit({
    required String goalId,
    required ApprovalTier tier,
    required String command,
    required int riskScore,
    required String ruleMatched,
    required String taskId,
    required String workerId,
    required bool autoApproved,
    String? gitRev,
  }) async {
    final entry = jsonEncode({
      'ts': DateTime.now().toIso8601String(),
      'tier': tier.name,
      'command': command,
      'risk_score': riskScore,
      'rule_matched': ruleMatched,
      'task_id': taskId,
      'worker': workerId,
      'auto_approved': autoApproved,
      if (gitRev != null) 'git_rev': gitRev,
    });
    await _appendLine(goalId, 'audit.jsonl', entry);
  }

  Future<void> logTruncation({
    required String goalId,
    required String field,
    required int removedChars,
  }) async {
    final entry = jsonEncode({
      'ts': DateTime.now().toIso8601String(),
      'event': 'truncated',
      'field': field,
      'removed_chars': removedChars,
    });
    await _appendLine(goalId, 'truncations.jsonl', entry);
  }

  /// Reads all log entries across files for the Goal Log Viewer screen (§16.9).
  Future<List<GoalLogEntry>> readAllEntries(String goalId) async {
    final dir = Directory(goalLogDir(goalId));
    if (!await dir.exists()) return const [];
    final entries = <GoalLogEntry>[];

    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      final lines = await entity.readAsLines();
      for (final line in lines) {
        if (line.trim().isEmpty) continue;
        try {
          final m = jsonDecode(line) as Map<String, dynamic>;
          final ts =
              DateTime.tryParse(m['ts']?.toString() ?? '') ?? DateTime.now();
          if (name == 'supervisor.jsonl') {
            entries.add(
              GoalLogEntry(
                ts: ts,
                source: 'Supervisor',
                taskId: (m['action'] ?? 'plan').toString(),
                summary: m['ok'] == true
                    ? 'Supervisor ${m['action']}'
                    : 'Supervisor JSON error (${m['action']})',
                detail: (m['raw'] ?? '').toString(),
                isError: m['ok'] != true,
              ),
            );
          } else if (name == 'verifier.jsonl') {
            entries.add(
              GoalLogEntry(
                ts: ts,
                source: 'Verifier',
                taskId: (m['action'] ?? 'verify').toString(),
                summary: m['ok'] == true
                    ? 'Verifier ${m['action']}'
                    : 'Verifier fail (${m['action']})',
                detail: (m['raw'] ?? '').toString(),
                isError: m['ok'] != true,
              ),
            );
          } else if (name == 'api-calls.jsonl') {
            final status = (m['status'] as num?)?.toInt() ?? 0;
            final retry = (m['retry'] as num?)?.toInt() ?? 0;
            entries.add(
              GoalLogEntry(
                ts: ts,
                source: 'API calls',
                taskId: (m['role'] ?? '').toString(),
                summary:
                    'API $status · ${m['role']} · ${m['key_alias']} · ${m['tokens']} tok',
                detail: line,
                isError: status >= 400 || status == 0,
                isRetry: retry > 0,
              ),
            );
          } else if (name == 'truncations.jsonl') {
            entries.add(
              GoalLogEntry(
                ts: ts,
                source: 'W1',
                taskId: 'context',
                summary:
                    'truncated: ${m['field']} (removed ${m['removed_chars']} chars)',
                detail: line,
                isTruncated: true,
              ),
            );
          } else if (name.startsWith('worker-')) {
            final w = (m['worker'] ?? 'W1').toString();
            final exitCode = (m['exit'] as num?)?.toInt() ?? 0;
            entries.add(
              GoalLogEntry(
                ts: ts,
                source: w,
                taskId: (m['task_id'] ?? '').toString(),
                summary: '$w tool: ${m['command']} (exit $exitCode)',
                detail: (m['output_tail'] ?? line).toString(),
                isError: exitCode != 0,
              ),
            );
          }
        } catch (_) {}
      }
    }

    entries.sort((a, b) => b.ts.compareTo(a.ts));
    return entries;
  }

  /// Reads all audit entries from `audit.jsonl` for the Audit Review screen.
  Future<List<Map<String, dynamic>>> readAuditEntries(String goalId) async {
    final file = File(p.join(goalLogDir(goalId), 'audit.jsonl'));
    if (!await file.exists()) return const [];
    final results = <Map<String, dynamic>>[];
    for (final line in await file.readAsLines()) {
      if (line.trim().isEmpty) continue;
      try {
        results.add(jsonDecode(line) as Map<String, dynamic>);
      } catch (_) {}
    }
    return results.reversed.toList();
  }

  Future<void> _enforceCap(File file) async {
    final len = await file.length();
    if (len <= maxGoalLogBytes) return;
    final lines = await file.readAsLines();
    final keepFrom = lines.length ~/ 3;
    await file.writeAsString(
      '${lines.sublist(keepFrom).join('\n')}\n',
      flush: true,
    );
  }
}
