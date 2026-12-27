import 'package:flutter/foundation.dart';
import '../agent_mode.dart';
import 'tool_provider.dart';

/// Central plugin registry for every agent capability (dsh "everything is a
/// plugin").
///
/// Built-in tools, MCP server tools and skill-scoped tools all register here.
/// The per-mode surface is *derived* from each provider's [ToolSurface] rather
/// than maintained as a parallel list, and both the provider list and the
/// OpenAI-shaped schema list are memoized per mode so that listing tools on
/// every chat send stays effectively free.
class ToolRegistry {
  ToolRegistry({this.onLog});

  /// Receives one line per lifecycle event. Defaults to [debugPrint].
  final void Function(String message)? onLog;

  final Map<String, ToolProvider> _providers = <String, ToolProvider>{};
  final Map<AgentMode, List<ToolProvider>> _modeCache =
      <AgentMode, List<ToolProvider>>{};
  final Map<AgentMode, List<Map<String, dynamic>>> _schemaCache =
      <AgentMode, List<Map<String, dynamic>>>{};

  bool _disposed = false;

  int get length => _providers.length;
  bool get isEmpty => _providers.isEmpty;

  /// All registered tool names in registration order.
  List<String> get names => _providers.keys.toList(growable: false);

  void _log(String message) {
    final sink = onLog;
    if (sink != null) {
      sink(message);
    } else {
      debugPrint(message);
    }
  }

  void _invalidate() {
    _modeCache.clear();
    _schemaCache.clear();
  }

  /// Names that may never be replaced or removed once registered.
  ///
  /// The built-ins are protected: they carry the path sandbox, the SecretGuard
  /// chokepoint and the permission rules that the config is written against.
  /// Nothing mounted later may take one of their names, and unmounting a
  /// later tool must not be able to delete one.
  final Set<String> _protected = <String>{};

  /// Registers [provider].
  ///
  /// Pass [protected] for tools that must survive anything mounted later.
  /// A registration that collides with a protected name is refused, and a
  /// collision with an unprotected name is logged rather than silent.
  void register(ToolProvider provider, {bool protected = false}) {
    if (_disposed) {
      _log('registry: ignored register "${provider.name}" after dispose');
      return;
    }
    if (!ToolProvider.namePattern.hasMatch(provider.name)) {
      _log(
        'registry: rejected "${provider.name}" — '
        'name must match ^[A-Za-z0-9_-]{1,64}\$',
      );
      return;
    }
    if (_protected.contains(provider.name)) {
      _log(
        'registry: refused "${provider.name}" — a built-in owns that name',
      );
      return;
    }
    if (_providers.containsKey(provider.name)) {
      _log('registry: replacing existing tool "${provider.name}"');
    }
    _providers[provider.name] = provider;
    if (protected) _protected.add(provider.name);
    _invalidate();
  }

  void registerAll(Iterable<ToolProvider> providers, {bool protected = false}) {
    for (final provider in providers) {
      register(provider, protected: protected);
    }
  }

  /// Removes one tool and runs its cleanup. Returns false when absent.
  Future<bool> unregister(String name) async {
    if (_protected.contains(name)) {
      _log('registry: refused to unregister built-in "$name"');
      return false;
    }
    final removed = _providers.remove(name);
    if (removed == null) return false;
    _invalidate();
    await _safeUnload(removed);
    return true;
  }

  /// Removes a block of tools (e.g. every tool of one MCP server).
  Future<int> unregisterAll(Iterable<String> toolNames) async {
    var count = 0;
    for (final name in toolNames.toList(growable: false)) {
      if (await unregister(name)) count++;
    }
    return count;
  }

  ToolProvider? lookup(String name) => _providers[name];

  bool contains(String name) => _providers.containsKey(name);

  /// Tools visible in [mode], optionally narrowed to [allowedTools] (used by
  /// skills and sub-agents to trim the surface further).
  List<ToolProvider> getTools(AgentMode mode, {Set<String>? allowedTools}) {
    final base = _modeCache.putIfAbsent(
      mode,
      () => List<ToolProvider>.unmodifiable(
        _providers.values.where((p) => _isVisible(mode, p)),
      ),
    );
    if (allowedTools == null) return base;
    return List<ToolProvider>.unmodifiable(
      base.where((p) => allowedTools.contains(p.name)),
    );
  }

  /// OpenAI-compatible tool schemas for [mode], ready for the LLM request.
  List<Map<String, dynamic>> schemasFor(
    AgentMode mode, {
    Set<String>? allowedTools,
  }) {
    if (allowedTools == null) {
      return _schemaCache.putIfAbsent(
        mode,
        () => List<Map<String, dynamic>>.unmodifiable(
          getTools(mode).map((p) => p.toSchema()),
        ),
      );
    }
    return List<Map<String, dynamic>>.unmodifiable(
      getTools(mode, allowedTools: allowedTools).map((p) => p.toSchema()),
    );
  }

  /// Whether [toolName] may run in [mode].
  ///
  /// A name this registry does not know is permitted only in Fast mode, which
  /// preserves the pre-registry behaviour: the mode gate waved unknown names
  /// through and the executor answered `Unknown tool: <name>`.
  bool isAllowedInMode(
    AgentMode mode,
    String toolName, {
    Set<String>? allowedTools,
  }) {
    if (allowedTools != null && !allowedTools.contains(toolName)) return false;
    final provider = _providers[toolName];
    if (provider == null) {
      return mode == AgentMode.fast || mode == AgentMode.goal;
    }
    return _isVisible(mode, provider);
  }

  bool _isVisible(AgentMode mode, ToolProvider provider) {
    return switch (mode) {
      AgentMode.fast || AgentMode.goal => true,
      AgentMode.planning => provider.surface == ToolSurface.readOnly,
      AgentMode.ask => provider.availableInAskMode,
    };
  }

  /// Releases every registered effect in reverse registration order, so a
  /// provider registered later never outlives one it depends on.
  Future<void> disposeAll() async {
    _disposed = true;
    final ordered = _providers.values.toList().reversed.toList();
    _providers.clear();
    // Cleared with the providers: a stale protected name would refuse the
    // built-in's own re-registration on the next engine start.
    _protected.clear();
    _invalidate();
    for (final provider in ordered) {
      await _safeUnload(provider);
    }
  }

  /// Re-opens a registry that was closed by [disposeAll] (engine restart).
  void reopen() {
    _disposed = false;
    _providers.clear();
    _protected.clear();
    _invalidate();
  }

  Future<void> _safeUnload(ToolProvider provider) async {
    try {
      await provider.onUnload();
      _log('registry: unloaded ${provider.name}');
    } catch (e) {
      _log('registry: onUnload failed for ${provider.name} — $e');
    }
  }
}
