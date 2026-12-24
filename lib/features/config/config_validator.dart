import 'dart:convert';
import '../../core/security/secure_key_store.dart';
import '../../engine/mcp/mcp_server_config.dart';
import 'config_models.dart';

/// Fast pure-Dart JSON + schema validator with exact line/column diagnostics
/// and plaintext API-key leak detection.
class ConfigValidator {
  const ConfigValidator._();

  static final List<RegExp> _secretPatterns = [
    RegExp(r'^sk-[A-Za-z0-9_-]{12,}$'),
    RegExp(r'^ghp_[A-Za-z0-9]{12,}$'),
    RegExp(r'^github_pat_[A-Za-z0-9_]{12,}$'),
    RegExp(r'^AIza[0-9A-Za-z_-]{12,}$'),
    RegExp(r'^xoxb-[0-9A-Za-z-]{12,}$'),
    RegExp(r'-----BEGIN [A-Z ]+PRIVATE KEY-----'),
  ];

  static ConfigValidationResult validate(ConfigFileKind kind, String rawJson) {
    Map<String, dynamic> parsed;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) {
        return const ConfigValidationResult(
          isValid: false,
          diagnostics: [
            ConfigDiagnostic(
              line: 1,
              column: 1,
              severity: ConfigDiagnosticSeverity.error,
              message: 'Root JSON value must be an object ({ ... }).',
            ),
          ],
        );
      }
      parsed = decoded;
    } on FormatException catch (e) {
      final (line, col) = _offsetToLineCol(rawJson, e.offset ?? 0);
      return ConfigValidationResult(
        isValid: false,
        diagnostics: [
          ConfigDiagnostic(
            line: line,
            column: col,
            severity: ConfigDiagnosticSeverity.error,
            message: 'JSON syntax error: ${e.message}',
          ),
        ],
      );
    }

    final diagnostics = <ConfigDiagnostic>[];
    final version = parsed['configVersion'];
    if (version != null && version is! int) {
      diagnostics.add(
        _errorAtKey(
          rawJson,
          'configVersion',
          'configVersion must be an integer.',
        ),
      );
    }

    switch (kind) {
      case ConfigFileKind.config:
        _validateAppConfig(rawJson, parsed, diagnostics);
      case ConfigFileKind.router:
        _validateRouterConfig(rawJson, parsed, diagnostics);
      case ConfigFileKind.permissions:
        _validatePermissionsConfig(rawJson, parsed, diagnostics);
      case ConfigFileKind.mcp:
        _validateListField(rawJson, parsed, 'servers', diagnostics);
        _validateMcpServers(rawJson, parsed, diagnostics);
      case ConfigFileKind.schedules:
        _validateListField(rawJson, parsed, 'tasks', diagnostics);
      case ConfigFileKind.project:
        break;
    }

    _scanPlaintextSecrets(rawJson, parsed, diagnostics);

    final hasErrors = diagnostics.any(
      (d) => d.severity == ConfigDiagnosticSeverity.error,
    );
    return ConfigValidationResult(
      isValid: !hasErrors,
      parsed: parsed,
      diagnostics: diagnostics,
    );
  }

  /// Reports each unusable `servers` entry in `mcp.json` with the same reason
  /// [McpServerConfig.parseAll] would give, so the editor and the MCP tab agree.
  static void _validateMcpServers(
    String rawJson,
    Map<String, dynamic> map,
    List<ConfigDiagnostic> out,
  ) {
    final raw = map['servers'];
    if (raw is! List) return;
    final seen = <String>{};

    for (final entry in raw) {
      if (entry is! Map) {
        out.add(
          _errorAtKey(
            rawJson,
            'servers',
            'Every item in "servers" must be an object.',
          ),
        );
        continue;
      }
      final parsed = McpServerConfig.tryParse(Map<String, dynamic>.from(entry));
      final config = parsed.config;
      if (config == null) {
        out.add(
          _errorAtKey(
            rawJson,
            'servers',
            parsed.error ?? 'Unusable MCP server entry.',
          ),
        );
        continue;
      }
      if (!seen.add(config.name)) {
        out.add(
          _errorAtKey(
            rawJson,
            config.name,
            'Duplicate MCP server name "${config.name}".',
          ),
        );
      }
    }
  }

  static void _validateAppConfig(
    String rawJson,
    Map<String, dynamic> map,
    List<ConfigDiagnostic> out,
  ) {
    final app = map['app'];
    if (app is Map<String, dynamic>) {
      final theme = app['theme'];
      if (theme != null && !['dark', 'light', 'system'].contains(theme)) {
        out.add(
          _errorAtKey(
            rawJson,
            'theme',
            'theme must be "dark", "light", or "system".',
          ),
        );
      }
      final lang = app['language'];
      if (lang != null && lang != 'en') {
        out.add(_errorAtKey(rawJson, 'language', 'language must be "en".'));
      }
    }

    final server = map['server'];
    if (server is Map<String, dynamic>) {
      final port = server['port'];
      if (port != null && (port is! int || port < 1024 || port > 65535)) {
        out.add(
          _errorAtKey(
            rawJson,
            'port',
            'server.port must be an integer between 1024 and 65535.',
          ),
        );
      }
    }
  }

  static void _validateRouterConfig(
    String rawJson,
    Map<String, dynamic> map,
    List<ConfigDiagnostic> out,
  ) {
    final baseUrl = map['baseUrl'];
    if (baseUrl != null &&
        (baseUrl is! String || !baseUrl.startsWith('http'))) {
      out.add(
        _errorAtKey(
          rawJson,
          'baseUrl',
          'baseUrl must start with http:// or https://.',
        ),
      );
    }
    _validateListField(rawJson, map, 'providers', out);
    _validateListField(rawJson, map, 'fallbackOrder', out);
  }

  static void _validatePermissionsConfig(
    String rawJson,
    Map<String, dynamic> map,
    List<ConfigDiagnostic> out,
  ) {
    final preset = map['preset'];
    if (preset != null &&
        !['askAll', 'askRisky', 'autoSafe'].contains(preset)) {
      out.add(
        _errorAtKey(
          rawJson,
          'preset',
          'preset must be "askAll", "askRisky", or "autoSafe".',
        ),
      );
    }
    final tools = map['tools'];
    if (tools is Map<String, dynamic>) {
      for (final entry in tools.entries) {
        if (!['allow', 'ask', 'deny'].contains(entry.value)) {
          out.add(
            _errorAtKey(
              rawJson,
              entry.key,
              'Tool "${entry.key}" rule must be "allow", "ask", or "deny".',
            ),
          );
        }
      }
    }
  }

  static void _validateListField(
    String rawJson,
    Map<String, dynamic> map,
    String key,
    List<ConfigDiagnostic> out,
  ) {
    final val = map[key];
    if (val != null && val is! List) {
      out.add(_errorAtKey(rawJson, key, '"$key" must be a JSON array.'));
    }
  }

  static void _scanPlaintextSecrets(
    String rawJson,
    Map<String, dynamic> map,
    List<ConfigDiagnostic> out,
  ) {
    map.forEach((key, value) {
      if (value is String && !value.startsWith(kSecureStorePrefix)) {
        final matched = _secretPatterns.any((re) => re.hasMatch(value.trim()));
        if (matched) {
          final (line, col) = _findKeyLineCol(rawJson, key);
          out.add(
            ConfigDiagnostic(
              line: line,
              column: col,
              severity: ConfigDiagnosticSeverity.warning,
              message:
                  'Plaintext secret detected in "$key". Move it to Android Keystore.',
              secretFieldKey: key,
              secretValue: value.trim(),
            ),
          );
        }
      } else if (value is Map<String, dynamic>) {
        _scanPlaintextSecrets(rawJson, value, out);
      }
    });
  }

  static ConfigDiagnostic _errorAtKey(
    String rawJson,
    String key,
    String message,
  ) {
    final (line, col) = _findKeyLineCol(rawJson, key);
    return ConfigDiagnostic(
      line: line,
      column: col,
      severity: ConfigDiagnosticSeverity.error,
      message: message,
    );
  }

  static (int, int) _findKeyLineCol(String text, String key) {
    final idx = text.indexOf('"$key"');
    if (idx < 0) return (1, 1);
    return _offsetToLineCol(text, idx);
  }

  static (int, int) _offsetToLineCol(String text, int offset) {
    final clamped = offset.clamp(0, text.length);
    var line = 1;
    var col = 1;
    for (var i = 0; i < clamped; i++) {
      if (text.codeUnitAt(i) == 10) {
        line++;
        col = 1;
      } else {
        col++;
      }
    }
    return (line, col);
  }
}
