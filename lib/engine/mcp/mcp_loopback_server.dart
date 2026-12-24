import 'dart:convert';

import 'package:shelf/shelf.dart';

import 'mcp_protocol.dart';

/// A real MCP server hosted inside the app, served by [EngineServer] on
/// loopback at `POST /mcp`.
///
/// It exists because an Android device has no Node or Python runtime to host a
/// stdio example server, so this is the one MCP endpoint that is guaranteed to
/// work on any phone — useful both as the verification target and as a working
/// example users can point their own clients at.
///
/// [stopForTest] makes it answer 503 so the MCP tab can demonstrate the
/// amber → red → recovered status path without killing anything.
class McpLoopbackServer {
  McpLoopbackServer();

  static const String routePath = '/mcp';
  static const String serverName = 'dodroide-test';

  bool _running = true;

  bool get isRunning => _running;

  /// Makes the endpoint refuse requests, simulating a server that went away.
  void stopForTest() {
    _running = false;
  }

  void start() {
    _running = true;
  }

  /// The tools this server advertises.
  static List<Map<String, dynamic>> toolDefinitions() => [
    {
      'name': 'echo',
      'description':
          'Echo text straight back. Verifies that an MCP round trip works.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'text': {'type': 'string', 'description': 'Text to echo back.'},
        },
        'required': ['text'],
      },
    },
    {
      'name': 'get_time',
      'description':
          'Return the current date and time, in UTC or the device local zone.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'timezone': {
            'type': 'string',
            'description': '"utc" or "local" (default "local").',
          },
        },
        'required': <String>[],
      },
    },
  ];

  Future<Response> handle(Request request) async {
    if (!_running) {
      return Response(
        503,
        body: jsonEncode(
          McpProtocol.error(
            null,
            McpProtocol.internalError,
            'Test MCP server is stopped.',
          ),
        ),
        headers: const {'Content-Type': 'application/json'},
      );
    }

    final raw = await request.readAsString();
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return _json(
        McpProtocol.error(null, McpProtocol.parseError, 'Invalid JSON body.'),
      );
    }

    if (decoded is! Map) {
      return _json(
        McpProtocol.error(
          null,
          McpProtocol.invalidRequest,
          'Expected a JSON-RPC object.',
        ),
      );
    }

    final message = Map<String, dynamic>.from(decoded);
    final id = message['id'];
    final method = (message['method'] as String?) ?? '';
    final params = (message['params'] as Map?) ?? const {};

    // Notifications carry no id and expect no body.
    if (id == null) {
      return Response(202);
    }

    switch (method) {
      case McpProtocol.methodInitialize:
        return _json(
          McpProtocol.result(id, {
            'protocolVersion': McpProtocol.protocolVersion,
            'capabilities': {
              'tools': {'listChanged': false},
            },
            'serverInfo': {'name': serverName, 'version': '1.0.0'},
          }),
        );

      case McpProtocol.methodPing:
        return _json(McpProtocol.result(id, const {}));

      case McpProtocol.methodToolsList:
        return _json(McpProtocol.result(id, {'tools': toolDefinitions()}));

      case McpProtocol.methodToolsCall:
        return _json(_handleToolCall(id, Map<String, dynamic>.from(params)));

      default:
        return _json(
          McpProtocol.error(
            id,
            McpProtocol.methodNotFound,
            'Unsupported method "$method".',
          ),
        );
    }
  }

  Map<String, dynamic> _handleToolCall(Object id, Map<String, dynamic> params) {
    final name = (params['name'] as String?) ?? '';
    final args = Map<String, dynamic>.from(
      (params['arguments'] as Map?) ?? const {},
    );

    switch (name) {
      case 'echo':
        final text = args['text'];
        if (text is! String || text.isEmpty) {
          return McpProtocol.result(id, {
            'isError': true,
            'content': [
              {'type': 'text', 'text': 'echo requires a non-empty "text".'},
            ],
          });
        }
        return McpProtocol.result(id, {
          'content': [
            {'type': 'text', 'text': text},
          ],
        });

      case 'get_time':
        final zone = (args['timezone'] as String?)?.toLowerCase() ?? 'local';
        final now = zone == 'utc'
            ? DateTime.now().toUtc()
            : DateTime.now().toLocal();
        return McpProtocol.result(id, {
          'content': [
            {
              'type': 'text',
              'text': '${now.toIso8601String()} (${zone == 'utc' ? 'UTC' : 'local'})',
            },
          ],
        });

      default:
        return McpProtocol.error(
          id,
          McpProtocol.invalidParams,
          'Unknown tool "$name". Available: echo, get_time.',
        );
    }
  }

  Response _json(Map<String, dynamic> body) => Response.ok(
    jsonEncode(body),
    headers: const {'Content-Type': 'application/json'},
  );
}
