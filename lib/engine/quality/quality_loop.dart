import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Per-project configuration stored at `.dodroide/quality.json` (§1).
@immutable
class QualityConfig {
  const QualityConfig({
    this.lintCmd,
    this.testCmd,
    this.timeoutSec = 300,
    this.maxFixRounds = 2,
    this.runOn = const ['apply', 'merge'],
  });

  final String? lintCmd;
  final String? testCmd;
  final int timeoutSec;
  final int maxFixRounds;
  final List<String> runOn;

  bool shouldRunOn(String trigger) => runOn.contains(trigger);

  Map<String, dynamic> toJson() => {
    'lint_cmd': lintCmd,
    'test_cmd': testCmd,
    'timeout_s': timeoutSec,
    'max_fix_rounds': maxFixRounds,
    'run_on': runOn,
  };

  factory QualityConfig.fromJson(Map<String, dynamic> json) => QualityConfig(
    lintCmd: json['lint_cmd'] as String?,
    testCmd: json['test_cmd'] as String?,
    timeoutSec: ((json['timeout_s'] as num?)?.toInt() ?? 300).clamp(10, 1800),
    maxFixRounds: ((json['max_fix_rounds'] as num?)?.toInt() ?? 2).clamp(0, 10),
    runOn: ((json['run_on'] as List?) ?? const ['apply', 'merge'])
        .map((e) => e.toString())
        .toList(),
  );

  /// Auto-detects `.dodroide/quality.json` from project markers (§1).
  static Future<QualityConfig> loadOrDetect(String projectRoot) async {
    final cfgFile = File(p.join(projectRoot, '.dodroide', 'quality.json'));
    if (await cfgFile.exists()) {
      try {
        final raw = await cfgFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return QualityConfig.fromJson(decoded);
        }
      } catch (_) {}
    }

    if (await File(p.join(projectRoot, 'gradlew')).exists() ||
        await File(p.join(projectRoot, 'gradlew.bat')).exists()) {
      return const QualityConfig(testCmd: './gradlew test');
    }
    if (await File(p.join(projectRoot, 'pubspec.yaml')).exists()) {
      return const QualityConfig(
        lintCmd: 'flutter analyze',
        testCmd: 'flutter test',
      );
    }
    final pkgFile = File(p.join(projectRoot, 'package.json'));
    if (await pkgFile.exists()) {
      try {
        final pkg = jsonDecode(await pkgFile.readAsString()) as Map<String, dynamic>;
        final scripts = (pkg['scripts'] as Map?) ?? const {};
        return QualityConfig(
          lintCmd: scripts.containsKey('lint') ? 'npm run lint' : null,
          testCmd: scripts.containsKey('test') ? 'npm test' : null,
        );
      } catch (_) {
        return const QualityConfig(testCmd: 'npm test');
      }
    }
    return const QualityConfig();
  }
}

/// Structured lint/test diagnostic entry fed back to the worker loop (§1).
@immutable
class QualityError {
  const QualityError({
    required this.file,
    required this.line,
    required this.message,
  });

  final String file;
  final int line;
  final String message;

  String get dedupeKey => '$file:$line:${message.trim()}';

  String format() => '$file:$line: $message';

  Map<String, dynamic> toJson() => {
    'file': file,
    'line': line,
    'message': message,
  };
}

enum QualityLoopStatus { green, failedCanRetry, exhaustedRed, acceptedRed }

@immutable
class QualityRunResult {
  const QualityRunResult({
    required this.passed,
    required this.errors,
    required this.rawOutput,
    required this.round,
    this.command,
  });

  final bool passed;
  final List<QualityError> errors;
  final String rawOutput;
  final int round;
  final String? command;
}

typedef QualityCommandRunner = Future<({int exitCode, String output})> Function(
  String command,
  Duration timeout,
);

/// Deterministic **Quality Loop** runner & structured error parser (§1).
class QualityLoop {
  QualityLoop({
    required this.config,
    required this.runner,
    this.maxErrors = 60,
  });

  final QualityConfig config;
  final QualityCommandRunner runner;
  final int maxErrors;

  /// Parses & deduplicates `file:line: message` errors (≤ 60 entries).
  static final List<RegExp> _errorPatterns = [
    RegExp(r'([A-Za-z0-9_./\\-]+\.[A-Za-z]{1,6}):(\d+)(?::\d+)?\s*[:\-]\s*(.+)'),
    RegExp(r'e:\s*file:///([^\s:]+):(\d+)(?::\d+)?\s+(.+)'),
  ];

  List<QualityError> parseErrors(String output) {
    final seen = <String>{};
    final out = <QualityError>[];
    for (final line in output.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      for (final re in _errorPatterns) {
        final m = re.firstMatch(trimmed);
        if (m != null) {
          final err = QualityError(
            file: m.group(1)!.replaceAll('\\', '/'),
            line: int.tryParse(m.group(2)!) ?? 1,
            message: m.group(3)!.trim(),
          );
          if (seen.add(err.dedupeKey)) {
            out.add(err);
            if (out.length >= maxErrors) return out;
          }
          break;
        }
      }
    }
    return out;
  }

  /// Runs configured `lint_cmd` and `test_cmd` (Tier-0, no approval needed).
  Future<QualityRunResult> runChecks({int round = 0}) async {
    final cmds = [
      if (config.lintCmd != null && config.lintCmd!.trim().isNotEmpty)
        config.lintCmd!.trim(),
      if (config.testCmd != null && config.testCmd!.trim().isNotEmpty)
        config.testCmd!.trim(),
    ];
    if (cmds.isEmpty) {
      return QualityRunResult(
        passed: true,
        errors: const [],
        rawOutput: 'No lint/test command configured.',
        round: round,
      );
    }

    final timeout = Duration(seconds: config.timeoutSec);
    final buf = StringBuffer();
    final allErrors = <QualityError>[];
    var passed = true;

    for (final cmd in cmds) {
      final res = await runner(cmd, timeout);
      buf
        ..writeln('> $cmd [exit ${res.exitCode}]')
        ..writeln(res.output);
      if (res.exitCode != 0) {
        passed = false;
        allErrors.addAll(parseErrors(res.output));
      }
    }

    // Deduplicate combined errors and cap at maxErrors.
    final seen = <String>{};
    final deduped = <QualityError>[];
    for (final e in allErrors) {
      if (seen.add(e.dedupeKey)) {
        deduped.add(e);
        if (deduped.length >= maxErrors) break;
      }
    }

    return QualityRunResult(
      passed: passed,
      errors: deduped,
      rawOutput: buf.toString().trim(),
      round: round,
      command: cmds.join(' && '),
    );
  }

  /// Builds the error-feedback prompt sent back into the same worker session.
  static String buildFixPrompt(QualityRunResult result) {
    final buf = StringBuffer()
      ..writeln('Quality Loop failed (round ${result.round}/${result.round}). Fix these errors:');
    if (result.errors.isEmpty) {
      buf.writeln(result.rawOutput);
    } else {
      for (final err in result.errors) {
        buf.writeln('- ${err.format()}');
      }
    }
    return buf.toString().trim();
  }

  QualityLoopStatus evaluateStatus({
    required QualityRunResult result,
    required bool userAcceptedRed,
  }) {
    if (result.passed) return QualityLoopStatus.green;
    if (userAcceptedRed) return QualityLoopStatus.acceptedRed;
    if (result.round < config.maxFixRounds) {
      return QualityLoopStatus.failedCanRetry;
    }
    return QualityLoopStatus.exhaustedRed;
  }
}
