import 'dart:async';

import 'mcp_protocol.dart';
import 'mcp_transport.dart';

/// One MCP server connection: handshake, tool discovery and tool invocation.
///
/// Every request is id-correlated against [McpTransport.incoming] and bounded
/// by a timeout, so a server that stalls can never hold the agent loop open.
class McpClient {
  McpClient({
    required this.transport,
    this.connectTimeout = const Duration(seconds: 30),
    this.callTimeout = const Duration(seconds: 120),
  });

  final McpTransport transport;
  final Duration connectTimeout;
  final Duration callTimeout;

  final Map<Object, Completer<Map<String, dynamic>>> _pending =
      <Object, Completer<Map<String, dynamic>>>{};

  StreamSubscription<Map<String, dynamic>>? _sub;
  int _nextId = 1;
  bool _initialized = false;
  bool _disposed = false;

  Map<String, dynamic>? _serverInfo;

  bool get isInitialized => _initialized;

  /// `serverInfo` from the `initialize` result, when the server sent one.
  Map<String, dynamic>? get serverInfo => _serverInfo;

  String? get lastError => transport.lastError;

  /// Connects the transport and completes the MCP handshake.
  Future<void> initialize() async {
    if (_disposed) throw StateError('client disposed');

    await transport.connect().timeout(connectTimeout);

    _sub = transport.incoming.listen(
      _dispatch,
      onError: (Object e) => _failAllPending('transport error: $e'),
      onDone: () => _failAllPending('server closed the connection'),
    );

    final result = await _request(
      McpProtocol.methodInitialize,
      McpProtocol.initializeParams(),
      timeout: connectTimeout,
    );

    final info = result['serverInfo'];
    if (info is Map) _serverInfo = Map<String, dynamic>.from(info);

    await transport.send(McpProtocol.notification(McpProtocol.methodInitialized));
    _initialized = true;
  }

  /// Lists every tool the server offers, following `nextCursor` pagination.
  Future<List<McpToolDescriptor>> listTools() async {
    final tools = <McpToolDescriptor>[];
    String? cursor;
    var pages = 0;

    do {
      final result = await _request(
        McpProtocol.methodToolsList,
        cursor == null ? const <String, dynamic>{} : {'cursor': cursor},
        timeout: connectTimeout,
      );
      final raw = (result['tools'] as List?) ?? const [];
      for (final entry in raw) {
        if (entry is! Map) continue;
        final descriptor = McpToolDescriptor.fromJson(
          Map<String, dynamic>.from(entry),
        );
        if (descriptor.name.isNotEmpty) tools.add(descriptor);
      }
      final next = result['nextCursor'];
      cursor = next is String && next.isNotEmpty ? next : null;
      pages++;
    } while (cursor != null && pages < 20);

    return tools;
  }

  /// Calls [toolName] and returns the flattened text result.
  Future<String> callTool(String toolName, Map<String, dynamic> args) async {
    final result = await _request(McpProtocol.methodToolsCall, {
      'name': toolName,
      'arguments': args,
    }, timeout: callTimeout);
    return flattenToolResult(result);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    Map<String, dynamic> params, {
    required Duration timeout,
  }) async {
    if (_disposed) throw StateError('client disposed');
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;

    try {
      await transport.send(McpProtocol.request(id, method, params));
    } catch (e) {
      _pending.remove(id);
      rethrow;
    }

    try {
      return await completer.future.timeout(
        timeout,
        onTimeout: () => throw TimeoutException(
          'MCP $method timed out after ${timeout.inSeconds}s',
          timeout,
        ),
      );
    } finally {
      _pending.remove(id);
    }
  }

  void _dispatch(Map<String, dynamic> message) {
    final id = message['id'];
    if (id == null) return; // Server-initiated notification; nothing to await.

    final completer = _pending[id];
    if (completer == null || completer.isCompleted) return;

    final error = message['error'];
    if (error is Map) {
      completer.completeError(
        McpRpcException(
          (error['code'] as num?)?.toInt() ?? McpProtocol.internalError,
          (error['message'] ?? 'unknown error').toString(),
        ),
      );
      return;
    }

    final result = message['result'];
    completer.complete(
      result is Map ? Map<String, dynamic>.from(result) : <String, dynamic>{},
    );
  }

  void _failAllPending(String reason) {
    final waiting = List.of(_pending.values);
    _pending.clear();
    for (final completer in waiting) {
      if (!completer.isCompleted) {
        completer.completeError(StateError(reason));
      }
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _initialized = false;
    _failAllPending('client disposed');
    await _sub?.cancel();
    _sub = null;
    await transport.close();
  }
}
