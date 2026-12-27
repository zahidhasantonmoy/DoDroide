/// Runtime enforcement for the `guard` section of `config.json`.
///
/// Before this existed the three guard keys (`secretScan`, `blockedPaths`,
/// `redactSecretsInChat`) shipped as defaults that nothing read, so the config
/// promised protection the engine never applied. [SecretGuard] is the single
/// consumer: file tools ask [isPathBlocked] before touching a path, and the
/// chat/model boundary runs text through [redact].
library;

/// One secret-looking span found in text.
class SecretFinding {
  const SecretFinding({
    required this.label,
    required this.start,
    required this.end,
  });

  /// Human-readable rule name, e.g. `OpenAI-style key`.
  final String label;

  /// Character offsets of the match inside the scanned string.
  final int start;
  final int end;

  int get length => end - start;

  @override
  String toString() => 'SecretFinding($label @$start..$end)';
}

/// A single `blockedPaths` glob, compiled once.
///
/// Supports the subset the default config uses: `*` (one segment), `**` (any
/// number of segments, including none) and literal text. Matching is done on
/// POSIX-style relative paths and is case-insensitive, because SAF and FAT32
/// volumes both hand back inconsistent casing.
class PathGlob {
  PathGlob(this.pattern) : _regex = _compile(pattern);

  final String pattern;
  final RegExp _regex;

  static RegExp _compile(String pattern) {
    final normalized = pattern.replaceAll('\\', '/');
    final buffer = StringBuffer('^');
    var i = 0;
    while (i < normalized.length) {
      final ch = normalized[i];
      if (ch == '*') {
        final isDouble = i + 1 < normalized.length && normalized[i + 1] == '*';
        if (isDouble) {
          final hasSlash = i + 2 < normalized.length && normalized[i + 2] == '/';
          if (hasSlash) {
            // `**/` also matches zero leading segments, so `**/*.pem` catches
            // a bare `key.pem` at the project root.
            buffer.write('(?:.*/)?');
            i += 3;
          } else {
            buffer.write('.*');
            i += 2;
          }
          continue;
        }
        // Single star stops at a separator.
        buffer.write('[^/]*');
        i += 1;
        continue;
      }
      if (ch == '?') {
        buffer.write('[^/]');
        i += 1;
        continue;
      }
      buffer.write(RegExp.escape(ch));
      i += 1;
    }
    buffer.write(r'$');
    return RegExp(buffer.toString(), caseSensitive: false);
  }

  bool matches(String relativePath) {
    final clean = _normalizePath(relativePath);
    if (_regex.hasMatch(clean)) return true;
    // A bare name like `.env` should also match when it sits in a subfolder,
    // which is what users mean when they list it without a `**/` prefix.
    if (!pattern.contains('/')) {
      final base = clean.split('/').last;
      return _regex.hasMatch(base);
    }
    return false;
  }

  @override
  String toString() => 'PathGlob($pattern)';
}

String _normalizePath(String raw) {
  var clean = raw.replaceAll('\\', '/');
  while (clean.startsWith('./')) {
    clean = clean.substring(2);
  }
  while (clean.startsWith('/')) {
    clean = clean.substring(1);
  }
  return clean;
}

/// Thrown when a tool touches a path the guard protects.
class BlockedPathException implements Exception {
  const BlockedPathException(this.path, this.pattern);

  final String path;
  final String pattern;

  @override
  String toString() =>
      'BlockedPathException("$path"): matches guard.blockedPaths "$pattern"';
}

/// Enforces `guard.blockedPaths`, `guard.secretScan` and
/// `guard.redactSecretsInChat`.
class SecretGuard {
  SecretGuard({
    List<String> blockedPaths = const [],
    this.secretScan = true,
    this.redactSecretsInChat = true,
  }) : _globs = [for (final p in blockedPaths) PathGlob(p)];

  /// Builds a guard from the `guard` map inside `config.json`.
  ///
  /// A missing section falls back to the shipped defaults rather than to "no
  /// protection", so a user who deletes the key does not silently lose it.
  factory SecretGuard.fromConfig(Map<String, dynamic>? config) {
    final map = config ?? const <String, dynamic>{};
    final rawPaths = map['blockedPaths'];
    final paths = rawPaths is List
        ? [
            for (final entry in rawPaths)
              if (entry is String && entry.trim().isNotEmpty) entry.trim(),
          ]
        : defaultBlockedPaths;
    return SecretGuard(
      blockedPaths: paths,
      secretScan: map['secretScan'] as bool? ?? true,
      redactSecretsInChat: map['redactSecretsInChat'] as bool? ?? true,
    );
  }

  /// A guard that blocks nothing — for tests and for explicit opt-out.
  factory SecretGuard.disabled() => SecretGuard(
    blockedPaths: const [],
    secretScan: false,
    redactSecretsInChat: false,
  );

  static const List<String> defaultBlockedPaths = [
    '.env',
    '**/secrets/**',
    '**/*.pem',
    '**/id_rsa',
  ];

  /// Mask written in place of a detected secret.
  static const String mask = '[redacted]';

  final List<PathGlob> _globs;

  /// When false, [scan] and [redact] are no-ops.
  final bool secretScan;

  /// When false, [redact] is a no-op even if [secretScan] is on.
  final bool redactSecretsInChat;

  List<String> get blockedPaths => [for (final g in _globs) g.pattern];

  /// The pattern that blocks [relativePath], or null when it is allowed.
  String? blockingPattern(String relativePath) {
    if (relativePath.trim().isEmpty) return null;
    for (final glob in _globs) {
      if (glob.matches(relativePath)) return glob.pattern;
    }
    return null;
  }

  bool isPathBlocked(String relativePath) =>
      blockingPattern(relativePath) != null;

  /// Throws [BlockedPathException] when [relativePath] is protected.
  void assertPathAllowed(String relativePath) {
    final pattern = blockingPattern(relativePath);
    if (pattern != null) {
      throw BlockedPathException(relativePath, pattern);
    }
  }

  // Ordered most specific first: whichever rule matches a span wins, and a
  // generic high-entropy rule should not claim a span a named rule explains.
  static final List<({String label, RegExp regex})> _rules = [
    (label: 'Private key block', regex: RegExp(r'-----BEGIN[^-]{0,48}PRIVATE KEY-----[\s\S]*?-----END[^-]{0,48}PRIVATE KEY-----')),
    (label: 'AWS access key id', regex: RegExp(r'\b(?:AKIA|ASIA|AGPA|AIDA|AROA|ANPA|ANVA)[0-9A-Z]{16}\b')),
    (label: 'OpenAI-style key', regex: RegExp(r'\bsk-(?:proj-|ant-|or-)?[A-Za-z0-9_-]{16,}\b')),
    (label: 'Anthropic key', regex: RegExp(r'\bsk-ant-[A-Za-z0-9_-]{16,}\b')),
    (label: 'GitHub token', regex: RegExp(r'\bgh[pousr]_[A-Za-z0-9]{16,}\b')),
    (label: 'Google API key', regex: RegExp(r'\bAIza[0-9A-Za-z_-]{35}\b')),
    (label: 'Slack token', regex: RegExp(r'\bxox[abprs]-[A-Za-z0-9-]{10,}\b')),
    (label: 'JWT', regex: RegExp(r'\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b')),
    (label: 'Bearer token', regex: RegExp(r'(?<=[Bb]earer\s)[A-Za-z0-9._~+/=-]{20,}')),
    (
      label: 'Assigned secret',
      // `API_KEY = "...."`, `password: '...'` and friends: the name carries the
      // signal, so the value only needs to be non-trivial.
      regex: RegExp(
        r'''(?<=(?:[A-Za-z0-9_.-]*(?:SECRET|TOKEN|PASSWORD|PASSWD|APIKEY|API_KEY|ACCESS_KEY|PRIVATE_KEY|CLIENT_SECRET)[A-Za-z0-9_.-]*)\s{0,4}[:=]\s{0,4}["']?)[^\s"'`,;]{8,}''',
        caseSensitive: false,
      ),
    ),
  ];

  /// Every secret-looking span in [text], sorted by position, non-overlapping.
  List<SecretFinding> scan(String text) {
    if (!secretScan || text.isEmpty) return const [];
    final found = <SecretFinding>[];
    for (final rule in _rules) {
      for (final match in rule.regex.allMatches(text)) {
        if (match.start == match.end) continue;
        final overlaps = found.any(
          (f) => match.start < f.end && f.start < match.end,
        );
        if (overlaps) continue;
        found.add(
          SecretFinding(
            label: rule.label,
            start: match.start,
            end: match.end,
          ),
        );
      }
    }
    found.sort((a, b) => a.start.compareTo(b.start));
    return found;
  }

  bool hasSecrets(String text) => scan(text).isNotEmpty;

  /// [text] with every detected secret replaced by [mask].
  ///
  /// Returns [text] unchanged when scanning or chat redaction is off, so the
  /// config keys behave the way their names read.
  String redact(String text) {
    if (!secretScan || !redactSecretsInChat) return text;
    final findings = scan(text);
    if (findings.isEmpty) return text;
    final buffer = StringBuffer();
    var cursor = 0;
    for (final finding in findings) {
      buffer.write(text.substring(cursor, finding.start));
      buffer.write(mask);
      cursor = finding.end;
    }
    buffer.write(text.substring(cursor));
    return buffer.toString();
  }

  /// Rule names behind the secrets in [text], de-duplicated, for UI notices.
  List<String> describe(String text) {
    final labels = <String>{};
    for (final finding in scan(text)) {
      labels.add(finding.label);
    }
    return labels.toList()..sort();
  }
}
