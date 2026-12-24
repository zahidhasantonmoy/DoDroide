enum ToolPermissionDecision { allow, ask, deny }

/// Evaluates `app/permissions.json` rules before any agent tool executes.
class PermissionEvaluator {
  const PermissionEvaluator({
    this.preset = 'askRisky',
    this.toolRules = const {},
    this.blockedCommands = const ['rm -rf /', 'mkfs', 'dd if='],
    this.mcpDefault = ToolPermissionDecision.ask,
    this.mcpServerRules = const {},
  });

  factory PermissionEvaluator.fromConfig(Map<String, dynamic> map) {
    final preset = (map['preset'] as String?) ?? 'askRisky';
    final rawTools = (map['tools'] as Map?) ?? const {};
    final rules = <String, ToolPermissionDecision>{};
    rawTools.forEach((k, v) {
      rules[k.toString()] = decisionFrom(v);
    });
    final blocked =
        ((map['blockedCommands'] as List?) ??
                const ['rm -rf /', 'mkfs', 'dd if='])
            .map((e) => e.toString())
            .toList();

    // `mcp` section: a per-server allow/ask/deny map over a default.
    final rawMcp = (map['mcp'] as Map?) ?? const {};
    final mcpServers = <String, ToolPermissionDecision>{};
    ((rawMcp['servers'] as Map?) ?? const {}).forEach((k, v) {
      mcpServers[k.toString()] = decisionFrom(v);
    });

    return PermissionEvaluator(
      preset: preset,
      toolRules: rules,
      blockedCommands: blocked,
      mcpDefault: rawMcp['default'] == null
          ? ToolPermissionDecision.ask
          : decisionFrom(rawMcp['default']),
      mcpServerRules: mcpServers,
    );
  }

  static ToolPermissionDecision decisionFrom(Object? raw) {
    return switch (raw.toString()) {
      'allow' => ToolPermissionDecision.allow,
      'deny' => ToolPermissionDecision.deny,
      _ => ToolPermissionDecision.ask,
    };
  }

  final String preset;
  final Map<String, ToolPermissionDecision> toolRules;
  final List<String> blockedCommands;

  /// Fallback decision for MCP tools whose server has no explicit rule.
  final ToolPermissionDecision mcpDefault;

  /// Per-server MCP rules, keyed by server name.
  final Map<String, ToolPermissionDecision> mcpServerRules;

  /// Decision for an MCP tool. [mcpServerName] identifies the server, which
  /// cannot be recovered reliably from the registry name alone (a server may
  /// legally contain `_`).
  ToolPermissionDecision evaluateMcp(String mcpServerName, String toolName) {
    // An explicit per-tool rule still wins, so a single risky tool can be
    // pinned to ask or deny inside an otherwise allowed server.
    final explicit = toolRules[toolName];
    if (explicit != null) return explicit;
    final serverRule = mcpServerRules[mcpServerName];
    if (serverRule != null) {
      // askAll never silently allows.
      if (preset == 'askAll' && serverRule == ToolPermissionDecision.allow) {
        return ToolPermissionDecision.ask;
      }
      return serverRule;
    }
    if (preset == 'askAll' && mcpDefault == ToolPermissionDecision.allow) {
      return ToolPermissionDecision.ask;
    }
    return mcpDefault;
  }

  ToolPermissionDecision evaluate(
    String toolName,
    Map<String, dynamic> args, {
    String? mcpServerName,
  }) {
    if (mcpServerName != null) {
      return evaluateMcp(mcpServerName, toolName);
    }
    if (toolName == 'run_command') {
      final cmd = (args['command'] as String?) ?? '';
      for (final blocked in blockedCommands) {
        if (cmd.contains(blocked)) return ToolPermissionDecision.deny;
      }
    }

    if (preset == 'askAll') {
      final explicit = toolRules[toolName];
      return explicit == ToolPermissionDecision.deny
          ? ToolPermissionDecision.deny
          : ToolPermissionDecision.ask;
    }

    final rule = toolRules[toolName];
    if (rule != null) return rule;

    if (preset == 'autoSafe') {
      if (const {
        'read_file',
        'list_dir',
        'search_files',
        'web_fetch',
        'browser_open',
      }.contains(toolName)) {
        return ToolPermissionDecision.allow;
      }
    }

    return const {
          'read_file',
          'list_dir',
          'search_files',
          'browser_open',
          'browser_snapshot',
          'browser_click',
          'browser_type',
          'browser_press_key',
          'browser_scroll',
          'browser_extract',
        }.contains(toolName)
        ? ToolPermissionDecision.allow
        : ToolPermissionDecision.ask;
  }
}
