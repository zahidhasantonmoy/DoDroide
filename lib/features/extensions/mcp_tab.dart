import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/engine_controller.dart';
import '../../engine/mcp/mcp_loopback_server.dart';
import '../../engine/mcp/mcp_manager.dart';
import '../../engine/mcp/mcp_server_config.dart';
import '../config/config_models.dart';
import '../config/config_repository.dart';

/// MCP tab: every configured server with its live status, the tools it
/// contributes, and an Add server sheet that writes back to `app/mcp.json`.
class McpTab extends ConsumerWidget {
  const McpTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final manager = ref.watch(mcpManagerProvider);

    // Seeded with the manager's current list so the first frame is not empty.
    final statesAsync = ref.watch(mcpServerStatesProvider);
    final states = statesAsync.valueOrNull ?? manager.servers;

    return ListView(
      padding: const EdgeInsets.all(CadenceSpacing.lg),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'MCP servers',
                style: CadenceTypography.headlineMd.copyWith(
                  color: c.onSurface,
                ),
              ),
            ),
            CadenceButton(
              label: 'Add server',
              icon: Icons.add,
              variant: CadenceButtonVariant.secondary,
              onPressed: () => _openAddSheet(context, ref),
            ),
          ],
        ),
        const SizedBox(height: CadenceSpacing.sm),
        Text(
          'Each connected server contributes its tools to the agent. Tools are '
          'named server:tool and ask for approval before they run.',
          style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
        ),
        const SizedBox(height: CadenceSpacing.lg),
        if (states.isEmpty)
          const CadenceStateCard(
            title: 'No MCP servers configured',
            description:
                'Add a server to connect external tools, or enable the built-in '
                '"dodroide-test" server to verify the connection path.',
            badgeLabel: 'Empty',
            badgeTone: CadenceChipTone.neutral,
            icon: Icons.extension_outlined,
          )
        else
          for (final state in states) ...[
            _McpServerCard(state: state),
            const SizedBox(height: CadenceSpacing.md),
          ],
      ],
    );
  }

  static Future<void> _openAddSheet(BuildContext context, WidgetRef ref) async {
    final config = await showModalBottomSheet<McpServerConfig>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _AddServerSheet(),
    );
    if (config == null || !context.mounted) return;
    await _mutateServers(
      context,
      ref,
      (servers) => [...servers.where((s) => s.name != config.name), config],
      successMessage: 'Added MCP server "${config.name}".',
    );
  }

  /// Applies [transform] to the `servers` array and saves `mcp.json`.
  static Future<void> _mutateServers(
    BuildContext context,
    WidgetRef ref,
    List<McpServerConfig> Function(List<McpServerConfig> servers) transform, {
    required String successMessage,
  }) async {
    final controller = ref.read(configControllerProvider.notifier);
    final bundle = ref.read(configControllerProvider).valueOrNull;
    final current =
        bundle?.lastGoodMaps[ConfigFileKind.mcp] ?? ConfigDefaults.mcpConfig();

    final parsed = McpServerConfig.parseAll(current);
    final updated = transform(parsed.servers);

    final nextJson = const JsonEncoder.withIndent('  ').convert({
      ...current,
      'servers': updated.map((s) => s.toJson()).toList(),
    });

    final result = await controller.saveConfigFile(
      ConfigFileKind.mcp,
      '$nextJson\n',
    );
    if (!context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.isValid
              ? successMessage
              : 'Could not save mcp.json: '
                    '${result.diagnostics.first.message}',
        ),
      ),
    );
  }
}

class _McpServerCard extends ConsumerWidget {
  const _McpServerCard({required this.state});

  final McpServerState state;

  (String, CadenceChipTone, IconData) get _statusVisual => switch (state.status) {
    McpServerStatus.connected => (
      'Connected',
      CadenceChipTone.success,
      Icons.check_circle_outline,
    ),
    McpServerStatus.starting => (
      'Starting…',
      CadenceChipTone.warning,
      Icons.sync,
    ),
    McpServerStatus.idle => (
      'Idle',
      CadenceChipTone.warning,
      Icons.pause_circle_outline,
    ),
    McpServerStatus.error => (
      'Error',
      CadenceChipTone.error,
      Icons.error_outline,
    ),
    McpServerStatus.disabled => (
      'Disabled',
      CadenceChipTone.neutral,
      Icons.block,
    ),
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final (statusLabel, tone, icon) = _statusVisual;
    final isBuiltInTest = state.name == McpLoopbackServer.serverName;

    return Container(
      decoration: BoxDecoration(
        color: c.surfaceContainer,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.outlineVariant),
      ),
      padding: const EdgeInsets.all(CadenceSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: c.primary),
              const SizedBox(width: CadenceSpacing.sm),
              Expanded(
                child: Text(
                  state.name,
                  style: CadenceTypography.labelLg.copyWith(color: c.onSurface),
                ),
              ),
              CadenceStatusChip(label: statusLabel, tone: tone),
              const SizedBox(width: CadenceSpacing.sm),
              // Its own semantics node, so the toggle is reachable on its own
              // by a screen reader and by UI tests; without it Flutter merges
              // the whole card into one unlabelled switch.
              Semantics(
                container: true,
                label: 'Enable ${state.name}',
                toggled: state.config.enabled,
                child: Switch(
                  value: state.config.enabled,
                  onChanged: (next) => _setEnabled(context, ref, next),
                ),
              ),
            ],
          ),
          const SizedBox(height: CadenceSpacing.xs),
          Text(
            '${state.config.transport.name} · ${state.config.endpointLabel}',
            style: CadenceTypography.monoSm.copyWith(
              color: c.onSurfaceVariant,
            ),
          ),
          if (state.lastError != null) ...[
            const SizedBox(height: CadenceSpacing.sm),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(CadenceSpacing.sm),
              decoration: BoxDecoration(
                color: c.errorContainer,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
              ),
              child: Text(
                state.lastError!,
                style: CadenceTypography.bodySm.copyWith(
                  color: c.onErrorContainer,
                ),
              ),
            ),
          ],
          if (state.tools.isNotEmpty) ...[
            const SizedBox(height: CadenceSpacing.sm),
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(
                  bottom: CadenceSpacing.sm,
                ),
                title: Text(
                  '${state.tools.length} tool(s)',
                  style: CadenceTypography.labelSm.copyWith(color: c.onSurface),
                ),
                children: [
                  for (final tool in state.tools)
                    Padding(
                      padding: const EdgeInsets.only(bottom: CadenceSpacing.sm),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${state.name}:${tool.name}',
                            style: CadenceTypography.monoSm.copyWith(
                              color: c.primary,
                            ),
                          ),
                          if (tool.description.isNotEmpty)
                            Text(
                              tool.description,
                              style: CadenceTypography.bodySm.copyWith(
                                color: c.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: CadenceSpacing.sm),
          Wrap(
            spacing: CadenceSpacing.sm,
            runSpacing: CadenceSpacing.sm,
            children: [
              if (state.config.enabled)
                CadenceButton(
                  label: state.status == McpServerStatus.error
                      ? 'Retry'
                      : 'Reconnect',
                  icon: Icons.refresh,
                  variant: CadenceButtonVariant.secondary,
                  onPressed: () =>
                      ref.read(mcpManagerProvider).reconnect(state.name),
                ),
              if (isBuiltInTest) _TestServerToggle(serverName: state.name),
              if (!isBuiltInTest)
                CadenceButton(
                  label: 'Remove',
                  icon: Icons.delete_outline,
                  variant: CadenceButtonVariant.destructive,
                  onPressed: () => _remove(context, ref),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _setEnabled(
    BuildContext context,
    WidgetRef ref,
    bool enabled,
  ) async {
    await McpTab._mutateServers(
      context,
      ref,
      (servers) => [
        for (final s in servers)
          if (s.name == state.name) s.copyWith(enabled: enabled) else s,
      ],
      successMessage: enabled
          ? 'Enabled "${state.name}".'
          : 'Disabled "${state.name}" — its tools were removed.',
    );
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Remove "${state.name}"?'),
        content: const Text(
          'The server is disconnected and its tools are removed from the agent. '
          'The entry is deleted from mcp.json.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await McpTab._mutateServers(
      context,
      ref,
      (servers) => servers.where((s) => s.name != state.name).toList(),
      successMessage: 'Removed "${state.name}".',
    );
  }
}

/// Stops and restarts the in-app example server, so the status path can be
/// exercised on a device without killing a real process.
class _TestServerToggle extends ConsumerStatefulWidget {
  const _TestServerToggle({required this.serverName});

  final String serverName;

  @override
  ConsumerState<_TestServerToggle> createState() => _TestServerToggleState();
}

class _TestServerToggleState extends ConsumerState<_TestServerToggle> {
  @override
  Widget build(BuildContext context) {
    // Watch the engine so the control disappears while it is down.
    ref.watch(engineControllerProvider);
    final loopback = ref
        .read(engineControllerProvider.notifier)
        .mcpLoopback;
    if (loopback == null) {
      return const CadenceStatusChip(
        label: 'Engine offline',
        tone: CadenceChipTone.warning,
      );
    }

    final running = loopback.isRunning;
    return CadenceButton(
      label: running ? 'Stop test server' : 'Start test server',
      icon: running ? Icons.stop_circle_outlined : Icons.play_circle_outline,
      variant: CadenceButtonVariant.secondary,
      onPressed: () async {
        if (running) {
          loopback.stopForTest();
        } else {
          loopback.start();
        }
        setState(() {});
        if (!running) {
          await ref.read(mcpManagerProvider).reconnect(widget.serverName);
        }
      },
    );
  }
}

class _AddServerSheet extends StatefulWidget {
  const _AddServerSheet();

  @override
  State<_AddServerSheet> createState() => _AddServerSheetState();
}

class _AddServerSheetState extends State<_AddServerSheet> {
  final _nameCtrl = TextEditingController();
  final _commandCtrl = TextEditingController();
  final _argsCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  final List<({TextEditingController key, TextEditingController value})> _env =
      [];

  McpTransportKind _transport = McpTransportKind.stdio;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _commandCtrl.dispose();
    _argsCtrl.dispose();
    _urlCtrl.dispose();
    for (final row in _env) {
      row.key.dispose();
      row.value.dispose();
    }
    super.dispose();
  }

  void _addEnvRow() {
    setState(() {
      _env.add((key: TextEditingController(), value: TextEditingController()));
    });
  }

  void _submit() {
    final env = <String, String>{};
    for (final row in _env) {
      final key = row.key.text.trim();
      if (key.isEmpty) continue;
      env[key] = row.value.text;
    }

    final parsed = McpServerConfig.tryParse({
      'name': _nameCtrl.text.trim(),
      'transport': _transport.name,
      'command': _commandCtrl.text.trim(),
      'args': _argsCtrl.text
          .split(RegExp(r'\s+'))
          .where((a) => a.isNotEmpty)
          .toList(),
      'url': _urlCtrl.text.trim(),
      'env': env,
      'enabled': true,
    });

    final config = parsed.config;
    if (config == null) {
      setState(() => _error = parsed.error);
      return;
    }
    Navigator.of(context).pop(config);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final isStdio = _transport == McpTransportKind.stdio;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(CadenceSpacing.radiusLg),
          ),
        ),
        padding: const EdgeInsets.all(CadenceSpacing.lg),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Add MCP server',
                style: CadenceTypography.headlineMd.copyWith(
                  color: c.onSurface,
                ),
              ),
              const SizedBox(height: CadenceSpacing.lg),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  helperText: 'Letters, digits, _ or - (max 40)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: CadenceSpacing.md),
              DropdownButtonFormField<McpTransportKind>(
                value: _transport,
                decoration: const InputDecoration(
                  labelText: 'Transport',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final kind in McpTransportKind.values)
                    DropdownMenuItem(value: kind, child: Text(kind.name)),
                ],
                onChanged: (next) {
                  if (next != null) setState(() => _transport = next);
                },
              ),
              const SizedBox(height: CadenceSpacing.md),
              if (isStdio) ...[
                TextField(
                  controller: _commandCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Command',
                    helperText:
                        'Must be executable on this device — a /system/bin tool '
                        'or a bundled binary.',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: CadenceSpacing.md),
                TextField(
                  controller: _argsCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Arguments',
                    helperText: 'Space separated',
                    border: OutlineInputBorder(),
                  ),
                ),
              ] else
                TextField(
                  controller: _urlCtrl,
                  decoration: InputDecoration(
                    labelText: 'URL',
                    helperText: _transport == McpTransportKind.websocket
                        ? 'ws:// or wss://'
                        : 'http:// or https://',
                    border: const OutlineInputBorder(),
                  ),
                ),
              const SizedBox(height: CadenceSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      isStdio
                          ? 'Environment variables'
                          : 'Extra request headers',
                      style: CadenceTypography.labelSm.copyWith(
                        color: c.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: _addEnvRow,
                    icon: const Icon(Icons.add),
                    tooltip: 'Add entry',
                  ),
                ],
              ),
              for (var i = 0; i < _env.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: CadenceSpacing.sm),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _env[i].key,
                          decoration: const InputDecoration(
                            labelText: 'Key',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: CadenceSpacing.sm),
                      Expanded(
                        child: TextField(
                          controller: _env[i].value,
                          decoration: const InputDecoration(
                            labelText: 'Value',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => setState(() {
                          _env[i].key.dispose();
                          _env[i].value.dispose();
                          _env.removeAt(i);
                        }),
                        icon: const Icon(Icons.remove_circle_outline),
                        tooltip: 'Remove entry',
                      ),
                    ],
                  ),
                ),
              if (_error != null) ...[
                const SizedBox(height: CadenceSpacing.sm),
                Text(
                  _error!,
                  style: CadenceTypography.bodySm.copyWith(color: c.error),
                ),
              ],
              const SizedBox(height: CadenceSpacing.lg),
              Row(
                children: [
                  Expanded(
                    child: CadenceButton(
                      label: 'Cancel',
                      variant: CadenceButtonVariant.secondary,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: CadenceSpacing.md),
                  Expanded(
                    child: CadenceButton(label: 'Add', onPressed: _submit),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
