import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'mcp_server_config.dart';

/// A bidirectional JSON message channel to one MCP server.
///
/// Every implementation surfaces server messages on [incoming] and accepts
/// client messages through [send], so [McpClient] is transport-agnostic.
abstract class McpTransport {
  /// Server → client messages, as decoded JSON objects.
  Stream<Map<String, dynamic>> get incoming;

  /// Opens the channel. Throws on failure; the caller reports the reason.
  Future<void> connect();

  Future<void> send(Map<String, dynamic> message);

  Future<void> close();

  /// Last diagnostic the channel produced (stderr line, socket error, HTTP
  /// status), shown verbatim on the server's status card.
  String? get lastError;

  /// Builds the transport named by [config].
  static McpTransport forConfig(
    McpServerConfig config, {
    http.Client? httpClient,
    Map<String, String> extraHeaders = const {},
  }) {
    return switch (config.transport) {
      McpTransportKind.stdio => StdioTransport(
        command: config.command,
        args: config.args,
        env: config.env,
      ),
      McpTransportKind.http => HttpStreamableTransport(
        url: config.url,
        headers: {...config.env, ...extraHeaders},
        client: httpClient,
      ),
      McpTransportKind.sse => SseTransport(
        url: config.url,
        headers: {...config.env, ...extraHeaders},
        client: httpClient,
      ),
      McpTransportKind.websocket => WebSocketTransport(
        url: config.url,
        headers: {...config.env, ...extraHeaders},
      ),
    };
  }
}

/// Base class holding the broadcast plumbing every transport shares.
abstract class _BaseTransport implements McpTransport {
  final StreamController<Map<String, dynamic>> _incoming =
      StreamController<Map<String, dynamic>>.broadcast();

  String? _lastError;
  bool _closed = false;

  @override
  Stream<Map<String, dynamic>> get incoming => _incoming.stream;

  @override
  String? get lastError => _lastError;

  bool get isClosed => _closed;

  void recordError(String message) {
    _lastError = message;
  }

  void emitRaw(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || _incoming.isClosed) return;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) {
        _incoming.add(Map<String, dynamic>.from(decoded));
      } else if (decoded is List) {
        // Batched responses.
        for (final item in decoded) {
          if (item is Map) _incoming.add(Map<String, dynamic>.from(item));
        }
      }
    } catch (_) {
      // Servers often print banners or logs on the same channel; keep the most
      // recent one as a diagnostic instead of failing the connection.
      recordError(trimmed.length > 300 ? trimmed.substring(0, 300) : trimmed);
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
    await onClose();
    if (!_incoming.isClosed) await _incoming.close();
  }

  Future<void> onClose();
}

/// Newline-delimited JSON over a child process's stdin/stdout.
///
/// On Android this only works for an executable the platform permits — a
/// `/system/bin` tool or a binary in the app's native library directory — so a
/// failure to spawn is reported, never thrown at the chat loop.
class StdioTransport extends _BaseTransport {
  StdioTransport({
    required this.command,
    this.args = const [],
    this.env = const {},
  });

  final String command;
  final List<String> args;
  final Map<String, String> env;

  Process? _process;
  StreamSubscription<String>? _stdoutSub;
  StreamSubscription<String>? _stderrSub;

  int? get pid => _process?.pid;

  @override
  Future<void> connect() async {
    final process = await Process.start(
      command,
      args,
      environment: env.isEmpty ? null : env,
      runInShell: false,
    );
    _process = process;

    _stdoutSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(emitRaw, onError: (Object e) => recordError('stdout: $e'));

    _stderrSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final trimmed = line.trim();
          if (trimmed.isNotEmpty) recordError(trimmed);
        }, onError: (Object e) => recordError('stderr: $e'));

    unawaited(
      process.exitCode.then((code) {
        if (!isClosed) {
          recordError('process exited with code $code');
          unawaited(close());
        }
      }),
    );
  }

  @override
  Future<void> send(Map<String, dynamic> message) async {
    final process = _process;
    if (process == null) throw StateError('stdio transport is not connected');
    process.stdin.writeln(jsonEncode(message));
    await process.stdin.flush();
  }

  @override
  Future<void> onClose() async {
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    _stdoutSub = null;
    _stderrSub = null;
    final process = _process;
    _process = null;
    if (process != null) {
      try {
        await process.stdin.close();
      } catch (_) {}
      process.kill(ProcessSignal.sigterm);
    }
  }
}

/// MCP Streamable HTTP: each client message is POSTed, and the reply arrives
/// either as a single JSON object or as an SSE stream on that same response.
class HttpStreamableTransport extends _BaseTransport {
  HttpStreamableTransport({
    required this.url,
    this.headers = const {},
    http.Client? client,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  final String url;
  final Map<String, String> headers;
  final http.Client _client;
  final bool _ownsClient;

  String? _sessionId;
  final List<StreamSubscription<String>> _streams = [];

  String? get sessionId => _sessionId;

  @override
  Future<void> connect() async {
    // Streamable HTTP has no separate handshake; the first POST establishes
    // the session. Validate the URL early so a typo fails here, not mid-run.
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      throw ArgumentError('invalid MCP url: $url');
    }
  }

  @override
  Future<void> send(Map<String, dynamic> message) async {
    if (isClosed) throw StateError('http transport is closed');
    final request = http.Request('POST', Uri.parse(url))
      ..headers.addAll({
        'Content-Type': 'application/json',
        'Accept': 'application/json, text/event-stream',
        if (_sessionId != null) 'Mcp-Session-Id': _sessionId!,
        ...headers,
      })
      ..body = jsonEncode(message);

    final response = await _client.send(request);

    final returnedSession = response.headers['mcp-session-id'];
    if (returnedSession != null && returnedSession.isNotEmpty) {
      _sessionId = returnedSession;
    }

    if (response.statusCode == 202) {
      // Accepted with no body — correct for notifications.
      await response.stream.drain<void>();
      return;
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = await response.stream.bytesToString();
      recordError('HTTP ${response.statusCode}: ${_clip(body)}');
      throw HttpException(
        'MCP server answered HTTP ${response.statusCode}',
        uri: Uri.parse(url),
      );
    }

    final contentType = response.headers['content-type'] ?? '';
    if (contentType.contains('text/event-stream')) {
      _consumeEventStream(response.stream);
      return;
    }

    final body = await response.stream.bytesToString();
    emitRaw(body);
  }

  void _consumeEventStream(http.ByteStream stream) {
    late final StreamSubscription<String> sub;
    sub = stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (line.startsWith('data:')) {
              emitRaw(line.substring(5));
            }
          },
          onError: (Object e) => recordError('stream: $e'),
          onDone: () {
            _streams.remove(sub);
          },
          cancelOnError: true,
        );
    _streams.add(sub);
  }

  @override
  Future<void> onClose() async {
    for (final sub in List.of(_streams)) {
      await sub.cancel();
    }
    _streams.clear();
    if (_ownsClient) _client.close();
  }
}

/// Legacy HTTP+SSE: a long-lived GET carries server messages, and the first
/// `endpoint` event names the URL that client messages are POSTed to.
class SseTransport extends _BaseTransport {
  SseTransport({required this.url, this.headers = const {}, http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  final String url;
  final Map<String, String> headers;
  final http.Client _client;
  final bool _ownsClient;

  StreamSubscription<String>? _eventSub;
  final Completer<Uri> _endpointReady = Completer<Uri>();
  Uri? _postEndpoint;

  @override
  Future<void> connect() async {
    final request = http.Request('GET', Uri.parse(url))
      ..headers.addAll({'Accept': 'text/event-stream', ...headers});
    final response = await _client.send(request);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = await response.stream.bytesToString();
      recordError('HTTP ${response.statusCode}: ${_clip(body)}');
      throw HttpException(
        'MCP SSE endpoint answered HTTP ${response.statusCode}',
        uri: Uri.parse(url),
      );
    }

    var currentEvent = 'message';
    _eventSub = response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (line.startsWith('event:')) {
              currentEvent = line.substring(6).trim();
              return;
            }
            if (!line.startsWith('data:')) return;
            final data = line.substring(5).trim();
            if (currentEvent == 'endpoint') {
              if (!_endpointReady.isCompleted) {
                _postEndpoint = Uri.parse(url).resolve(data);
                _endpointReady.complete(_postEndpoint);
              }
              return;
            }
            emitRaw(data);
          },
          onError: (Object e) {
            recordError('sse: $e');
            if (!_endpointReady.isCompleted) {
              _endpointReady.completeError(e);
            }
          },
          cancelOnError: true,
        );

    // Servers that never announce an endpoint accept POSTs on the same URL.
    _postEndpoint = await _endpointReady.future
        .timeout(
          const Duration(seconds: 10),
          onTimeout: () => Uri.parse(url),
        )
        .catchError((Object _) => Uri.parse(url));
  }

  @override
  Future<void> send(Map<String, dynamic> message) async {
    final endpoint = _postEndpoint;
    if (endpoint == null) throw StateError('sse transport is not connected');
    final response = await _client.post(
      endpoint,
      headers: {'Content-Type': 'application/json', ...headers},
      body: jsonEncode(message),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      recordError('HTTP ${response.statusCode}: ${_clip(response.body)}');
      throw HttpException(
        'MCP server answered HTTP ${response.statusCode}',
        uri: endpoint,
      );
    }
    // A server may answer inline instead of over the event stream.
    if (response.body.trim().isNotEmpty) emitRaw(response.body);
  }

  @override
  Future<void> onClose() async {
    await _eventSub?.cancel();
    _eventSub = null;
    if (_ownsClient) _client.close();
  }
}

/// JSON frames over a WebSocket, via `dart:io` so no extra package is needed.
class WebSocketTransport extends _BaseTransport {
  WebSocketTransport({required this.url, this.headers = const {}});

  final String url;
  final Map<String, String> headers;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _sub;

  @override
  Future<void> connect() async {
    final socket = await WebSocket.connect(
      url,
      headers: headers.isEmpty ? null : headers,
    );
    _socket = socket;
    _sub = socket.listen(
      (dynamic frame) {
        if (frame is String) {
          emitRaw(frame);
        } else if (frame is List<int>) {
          emitRaw(utf8.decode(frame, allowMalformed: true));
        }
      },
      onError: (Object e) => recordError('websocket: $e'),
      onDone: () {
        if (!isClosed) {
          recordError('websocket closed (${socket.closeCode ?? 'no code'})');
          unawaited(close());
        }
      },
    );
  }

  @override
  Future<void> send(Map<String, dynamic> message) async {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) {
      throw StateError('websocket transport is not connected');
    }
    socket.add(jsonEncode(message));
  }

  @override
  Future<void> onClose() async {
    await _sub?.cancel();
    _sub = null;
    final socket = _socket;
    _socket = null;
    await socket?.close();
  }
}

String _clip(String value) {
  final trimmed = value.trim();
  return trimmed.length > 200 ? '${trimmed.substring(0, 200)}…' : trimmed;
}
