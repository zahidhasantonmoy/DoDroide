import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../tools/tool_registry.dart';
import 'mcp_client.dart';
import 'mcp_protocol.dart';
import 'mcp_server_config.dart';
import 'mcp_tool_provider.dart';
import 'mcp_transport.dart';

enum McpServerStatus { idle, starting, connected, error, disabled }

/// Observable state of one configured server, as the MCP tab renders it.
@immutable
class McpServerState {
  const McpServerState({
    required this.config,
    required this.status,
    this.lastError,
    this.tools = const [],
    this.connectedAt,
  });

  final McpServerConfig config;
  final McpServerStatus status;
  final String? lastError;
  final List<McpToolDescriptor> tools;
  final DateTime? connectedAt;

  String get name => config.name;

  McpServerState copyWith({
    McpServerConfig? config,
    McpServerStatus? status,
    String? lastError,
    bool clearError = false,
    List<McpToolDescriptor>? tools,
    DateTime? connectedAt,
    bool clearConnectedAt = false,
  }) {
    return McpServerState(
      config: config ?? this.config,
      status: status ?? this.status,
      lastError: clearError ? null : (lastError ?? this.lastError),
      tools: tools ?? this.tools,
      connectedAt: clearConnectedAt ? null : (connectedAt ?? this.connectedAt),
    );
  }
}

/// Live connection bookkeeping for one server.
class _ServerRuntime {
  _ServerRuntime(this.state);

  McpServerState state;
  McpClient? client;

  /// Registry names of the tools this server currently contributes.
  final List<String> registeredToolNames = [];

  /// Guards against two concurrent connect attempts for the same server.
  Future<void>? inFlight;
}

/// Owns every MCP connection and keeps the [ToolRegistry] in step with them.
///
/// Connecting happens off the chat path: [syncFromConfig] returns as soon as
/// each attempt is scheduled, and tools appear in the registry when their
/// handshake completes. Tool schemas are cached per connection and are never
/// re-fetched per turn.
class McpManager {
  McpManager({
    required this.registry,
    http.Client? httpClient,
    this.onLog,
    this.authHeaders = const <String, String>{},
    this.connectTimeout = const Duration(seconds: 30),
    this.callTimeout = const Duration(seconds: 120),
    McpTransport Function(McpServerConfig config)? transportFactory,
  }) : _httpClient = httpClient,
       _transportFactory = transportFactory;

  final ToolRegistry registry;
  final http.Client? _httpClient;
  final void Function(String message, {Object? error})? onLog;

  /// Headers added to every HTTP/SSE/WebSocket connection — used for the
  /// loopback server's engine token, which is regenerated on each engine boot.
  Map<String, String> authHeaders;

  final Duration connectTimeout;
  final Duration callTimeout;

  /// Overrides transport construction. Only tests pass this, to stand a fake
  /// server in place of a real process or socket.
  final McpTransport Function(McpServerConfig config)? _transportFactory;

  final Map<String, _ServerRuntime> _runtimes = <String, _ServerRuntime>{};
  final StreamController<List<McpServerState>> _changes =
      StreamController<List<McpServerState>>.broadcast();

  bool _disposed = false;

  /// Emits the full server list whenever any server's state changes.
  Stream<List<McpServerState>> get changes => _changes.stream;

  List<McpServerState> get servers =>
      _runtimes.values.map((r) => r.state).toList(growable: false);

  McpServerState? serverState(String name) => _runtimes[name]?.state;

  /// Servers that are enabled but not currently connected.
  bool get hasUnhealthyServer => _runtimes.values.any(
    (r) =>
        r.state.config.enabled && r.state.status != McpServerStatus.connected,
  );

  bool get hasErrorServer =>
      _runtimes.values.any((r) => r.state.status == McpServerStatus.error);

  void _log(String message, {Object? error}) {
    onLog?.call(message, error: error);
    debugPrint('mcp: $message${error == null ? '' : ' — $error'}');
  }

  void _emit() {
    if (!_disposed && !_changes.isClosed) _changes.add(servers);
  }

  void _setState(String name, McpServerState next) {
    final runtime = _runtimes[name];
    if (runtime == null) return;
    runtime.state = next;
    _emit();
  }

  /// Reconciles live connections with [configs]: new and newly-enabled servers
  /// connect, removed and disabled ones disconnect, changed ones reconnect.
  Future<void> syncFromConfig(List<McpServerConfig> configs) async {
    if (_disposed) return;
    final wanted = {for (final c in configs) c.name: c};

    // Drop servers that are gone from the config entirely.
    for (final name in _runtimes.keys.toList(growable: false)) {
      if (!wanted.containsKey(name)) {
        await _teardown(name, removeEntry: true);
      }
    }

    for (final config in configs) {
      final existing = _runtimes[config.name];

      if (existing == null) {
        _runtimes[config.name] = _ServerRuntime(
          McpServerState(
            config: config,
            status: config.enabled
                ? McpServerStatus.idle
                : McpServerStatus.disabled,
          ),
        );
        _emit();
        if (config.enabled) unawaited(connect(config.name));
        continue;
      }

      final previous = existing.state.config;
      final endpointChanged =
          previous.transport != config.transport ||
          previous.command != config.command ||
          previous.url != config.url ||
          !listEquals(previous.args, config.args) ||
          !mapEquals(previous.env, config.env);

      existing.state = existing.state.copyWith(config: config);

      if (!config.enabled) {
        await _teardown(config.name, removeEntry: false);
        _setState(
          config.name,
          existing.state.copyWith(
            status: McpServerStatus.disabled,
            tools: const [],
            clearError: true,
            clearConnectedAt: true,
          ),
        );
        continue;
      }

      if (endpointChanged || existing.client == null) {
        await _teardown(config.name, removeEntry: false);
        unawaited(connect(config.name));
      } else {
        _emit();
      }
    }
  }

  /// Opens one server's connection and mounts its tools into the registry.
  Future<void> connect(String name) async {
    final runtime = _runtimes[name];
    if (runtime == null || _disposed) return;

    final pending = runtime.inFlight;
    if (pending != null) return pending;

    final attempt = _connect(runtime);
    runtime.inFlight = attempt;
    try {
      await attempt;
    } finally {
      runtime.inFlight = null;
    }
  }

  Future<void> _connect(_ServerRuntime runtime) async {
    final config = runtime.state.config;
    if (!config.enabled) return;

    _setState(
      config.name,
      runtime.state.copyWith(
        status: McpServerStatus.starting,
        clearError: true,
      ),
    );

    McpClient? client;
    try {
      final transport =
          _transportFactory?.call(config) ??
          McpTransport.forConfig(
            config,
            httpClient: _httpClient,
            extraHeaders: config.isProcessBased ? const {} : authHeaders,
          );
      client = McpClient(
        transport: transport,
        connectTimeout: connectTimeout,
        callTimeout: callTimeout,
      );

      await client.initialize();
      final tools = await client.listTools();

      if (_disposed || !_runtimes.containsKey(config.name)) {
        await client.dispose();
        return;
      }

      runtime.client = client;
      _mountTools(runtime, tools);

      _setState(
        config.name,
        runtime.state.copyWith(
          status: McpServerStatus.connected,
          tools: tools,
          clearError: true,
          connectedAt: DateTime.now(),
        ),
      );
      _log(
        'connected "${config.name}" (${config.transport.name}) with '
        '${tools.length} tool(s)',
      );
    } catch (e) {
      await client?.dispose();
      runtime.client = null;
      await _unmountTools(runtime);
      final detail = client?.lastError ?? '$e';
      _setState(
        config.name,
        runtime.state.copyWith(
          status: McpServerStatus.error,
          lastError: _describe(e, detail),
          tools: const [],
          clearConnectedAt: true,
        ),
      );
      _log('connect failed for "${config.name}"', error: e);
    }
  }

  String _describe(Object error, String detail) {
    final text = error is TimeoutException
        ? 'handshake timed out after ${connectTimeout.inSeconds}s'
        : '$error';
    if (detail.isNotEmpty && detail != '$error') return '$text — $detail';
    return text;
  }

  void _mountTools(_ServerRuntime runtime, List<McpToolDescriptor> tools) {
    final serverName = runtime.state.config.name;
    for (final descriptor in tools) {
      final provider = McpToolProvider(
        serverName: serverName,
        descriptor: descriptor,
        invoker: (toolName, args) => _invoke(serverName, toolName, args),
      );
      registry.register(provider);
      runtime.registeredToolNames.add(provider.name);
    }
  }

  Future<void> _unmountTools(_ServerRuntime runtime) async {
    if (runtime.registeredToolNames.isEmpty) return;
    final names = List.of(runtime.registeredToolNames);
    runtime.registeredToolNames.clear();
    await registry.unregisterAll(names);
  }

  Future<String> _invoke(
    String serverName,
    String toolName,
    Map<String, dynamic> args,
  ) async {
    final runtime = _runtimes[serverName];
    final client = runtime?.client;
    if (runtime == null || client == null || !client.isInitialized) {
      final reason =
          runtime?.state.lastError ?? 'the connection is not established';
      return 'Error: MCP server "$serverName" is not connected ($reason). '
          'Retry after it restarts.';
    }

    try {
      return await client.callTool(toolName, args);
    } catch (e) {
      // A failed call usually means the connection died; mark it and let the
      // watchdog reconnect rather than leaving a stale "connected" chip.
      _setState(
        serverName,
        runtime.state.copyWith(
          status: McpServerStatus.error,
          lastError: client.lastError ?? '$e',
        ),
      );
      _log('tool call "$toolName" failed on "$serverName"', error: e);
      rethrow;
    }
  }

  /// Closes a server's connection and unmounts its tools.
  Future<void> disconnect(String name) => _teardown(name, removeEntry: false);

  /// Closes and immediately re-opens one server (the Retry action).
  Future<void> reconnect(String name) async {
    await _teardown(name, removeEntry: false);
    final runtime = _runtimes[name];
    if (runtime == null) return;
    _setState(
      name,
      runtime.state.copyWith(status: McpServerStatus.idle, clearError: true),
    );
    await connect(name);
  }

  /// Reconnects every enabled server that is not currently connected. Called
  /// from the engine watchdog tick.
  Future<void> retryUnhealthy() async {
    if (_disposed) return;
    for (final runtime in _runtimes.values.toList(growable: false)) {
      final state = runtime.state;
      if (!state.config.enabled) continue;
      if (state.status == McpServerStatus.connected) continue;
      if (runtime.inFlight != null) continue;
      unawaited(connect(state.config.name));
    }
  }

  Future<void> _teardown(String name, {required bool removeEntry}) async {
    final runtime = _runtimes[name];
    if (runtime == null) return;

    final client = runtime.client;
    runtime.client = null;
    await _unmountTools(runtime);
    if (client != null) {
      try {
        await client.dispose();
      } catch (e) {
        _log('dispose failed for "$name"', error: e);
      }
    }

    if (removeEntry) {
      _runtimes.remove(name);
      _log('removed "$name"');
    } else {
      runtime.state = runtime.state.copyWith(
        status: runtime.state.config.enabled
            ? McpServerStatus.idle
            : McpServerStatus.disabled,
        tools: const [],
        clearConnectedAt: true,
      );
    }
    _emit();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final name in _runtimes.keys.toList(growable: false)) {
      await _teardown(name, removeEntry: true);
    }
    _runtimes.clear();
    if (!_changes.isClosed) await _changes.close();
  }
}
