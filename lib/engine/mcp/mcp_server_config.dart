import 'package:flutter/foundation.dart';

enum McpTransportKind { stdio, http, sse, websocket }

McpTransportKind? parseTransportKind(String? raw) {
  return switch ((raw ?? '').trim().toLowerCase()) {
    'stdio' => McpTransportKind.stdio,
    'http' || 'streamable-http' || 'streamablehttp' => McpTransportKind.http,
    'sse' => McpTransportKind.sse,
    'websocket' || 'ws' => McpTransportKind.websocket,
    _ => null,
  };
}

/// One entry of the `servers` array in `app/mcp.json`.
@immutable
class McpServerConfig {
  const McpServerConfig({
    required this.name,
    required this.transport,
    this.command = '',
    this.args = const [],
    this.url = '',
    this.env = const {},
    this.enabled = true,
  });

  final String name;
  final McpTransportKind transport;
  final String command;
  final List<String> args;
  final String url;
  final Map<String, String> env;
  final bool enabled;

  bool get isProcessBased => transport == McpTransportKind.stdio;

  /// Human-readable endpoint for status cards.
  String get endpointLabel => isProcessBased
      ? ([command, ...args].where((s) => s.isNotEmpty).join(' '))
      : url;

  /// Parses one entry, returning `null` with a reason when it is unusable.
  static ({McpServerConfig? config, String? error}) tryParse(
    Map<String, dynamic> json,
  ) {
    final name = (json['name'] as String?)?.trim() ?? '';
    if (name.isEmpty) {
      return (config: null, error: 'server entry is missing "name"');
    }
    if (!RegExp(r'^[A-Za-z0-9_-]{1,40}$').hasMatch(name)) {
      return (
        config: null,
        error:
            'server "$name": name must be 1-40 chars of letters, digits, _ or -',
      );
    }

    final kind = parseTransportKind(json['transport'] as String?);
    if (kind == null) {
      return (
        config: null,
        error:
            'server "$name": transport must be stdio, http, sse or websocket',
      );
    }

    final command = (json['command'] as String?)?.trim() ?? '';
    final url = (json['url'] as String?)?.trim() ?? '';

    if (kind == McpTransportKind.stdio) {
      if (command.isEmpty) {
        return (
          config: null,
          error: 'server "$name": stdio transport requires "command"',
        );
      }
    } else {
      if (url.isEmpty) {
        return (
          config: null,
          error: 'server "$name": ${kind.name} transport requires "url"',
        );
      }
      final uri = Uri.tryParse(url);
      const allowed = {'http', 'https', 'ws', 'wss'};
      if (uri == null || !allowed.contains(uri.scheme)) {
        return (
          config: null,
          error:
              'server "$name": url must use http, https, ws or wss (got "$url")',
        );
      }
    }

    final rawArgs = json['args'];
    final rawEnv = json['env'];

    return (
      config: McpServerConfig(
        name: name,
        transport: kind,
        command: command,
        args: rawArgs is List
            ? rawArgs.map((e) => e.toString()).toList(growable: false)
            : const [],
        url: url,
        env: rawEnv is Map
            ? rawEnv.map((k, v) => MapEntry(k.toString(), v.toString()))
            : const {},
        enabled: json['enabled'] != false,
      ),
      error: null,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'transport': transport.name,
    if (isProcessBased) 'command': command,
    if (isProcessBased && args.isNotEmpty) 'args': args,
    if (!isProcessBased) 'url': url,
    if (env.isNotEmpty) 'env': env,
    'enabled': enabled,
  };

  McpServerConfig copyWith({bool? enabled, String? url}) => McpServerConfig(
    name: name,
    transport: transport,
    command: command,
    args: args,
    url: url ?? this.url,
    env: env,
    enabled: enabled ?? this.enabled,
  );

  /// Reads every valid entry out of a parsed `mcp.json` map, collecting the
  /// reason for each one it had to skip.
  static ({List<McpServerConfig> servers, List<String> errors}) parseAll(
    Map<String, dynamic>? mcpJson,
  ) {
    final servers = <McpServerConfig>[];
    final errors = <String>[];
    final raw = (mcpJson?['servers'] as List?) ?? const [];
    final seen = <String>{};

    for (final entry in raw) {
      if (entry is! Map) {
        errors.add('ignored a non-object entry in "servers"');
        continue;
      }
      final parsed = tryParse(Map<String, dynamic>.from(entry));
      final config = parsed.config;
      if (config == null) {
        errors.add(parsed.error ?? 'unusable server entry');
        continue;
      }
      if (!seen.add(config.name)) {
        errors.add('duplicate server name "${config.name}" — kept the first');
        continue;
      }
      servers.add(config);
    }
    return (servers: servers, errors: errors);
  }
}
