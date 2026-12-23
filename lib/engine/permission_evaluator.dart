enum ToolPermissionDecision { allow, ask, deny }

/// Evaluates `app/permissions.json` rules before any agent tool executes.
class PermissionEvaluator {
  const PermissionEvaluator({
    this.preset = 'askRisky',
    this.toolRules = const {},
    this.blockedCommands = const ['rm -rf /', 'mkfs', 'dd if='],
  });

  factory PermissionEvaluator.fromConfig(Map<String, dynamic> map) {
    final preset = (map['preset'] as String?) ?? 'askRisky';
    final rawTools = (map['tools'] as Map?) ?? const {};
    final rules = <String, ToolPermissionDecision>{};
    rawTools.forEach((k, v) {
      final str = v.toString();
      rules[k.toString()] = switch (str) {
        'allow' => ToolPermissionDecision.allow,
        'deny' => ToolPermissionDecision.deny,
        _ => ToolPermissionDecision.ask,
      };
    });
    final blocked =
        ((map['blockedCommands'] as List?) ??
                const ['rm -rf /', 'mkfs', 'dd if='])
            .map((e) => e.toString())
            .toList();
    return PermissionEvaluator(
      preset: preset,
      toolRules: rules,
      blockedCommands: blocked,
    );
  }

  final String preset;
  final Map<String, ToolPermissionDecision> toolRules;
  final List<String> blockedCommands;

  ToolPermissionDecision evaluate(String toolName, Map<String, dynamic> args) {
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
