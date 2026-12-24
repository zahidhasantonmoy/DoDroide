import 'package:flutter/foundation.dart';

/// JSON-RPC 2.0 message shapes and the Model Context Protocol method set
/// DoDroide speaks as a client.
///
/// Implemented in-house rather than through an SDK: the whole tool layer is
/// Dart, the wire format is small and stable, and a hand-rolled client stays
/// unit-testable against a fake transport with no process or socket.
class McpProtocol {
  const McpProtocol._();

  /// Protocol revision this client advertises during `initialize`.
  static const String protocolVersion = '2025-06-18';

  static const String clientName = 'dodroide';
  static const String clientVersion = '1.1.0';

  static const String methodInitialize = 'initialize';
  static const String methodInitialized = 'notifications/initialized';
  static const String methodToolsList = 'tools/list';
  static const String methodToolsCall = 'tools/call';
  static const String methodPing = 'ping';

  static Map<String, dynamic> request(
    Object id,
    String method, [
    Map<String, dynamic>? params,
  ]) {
    return {
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      if (params != null) 'params': params,
    };
  }

  static Map<String, dynamic> notification(
    String method, [
    Map<String, dynamic>? params,
  ]) {
    return {
      'jsonrpc': '2.0',
      'method': method,
      if (params != null) 'params': params,
    };
  }

  static Map<String, dynamic> result(Object id, Map<String, dynamic> value) {
    return {'jsonrpc': '2.0', 'id': id, 'result': value};
  }

  static Map<String, dynamic> error(
    Object? id,
    int code,
    String message,
  ) {
    return {
      'jsonrpc': '2.0',
      'id': id,
      'error': {'code': code, 'message': message},
    };
  }

  static Map<String, dynamic> initializeParams() => {
    'protocolVersion': protocolVersion,
    'capabilities': {'tools': <String, dynamic>{}},
    'clientInfo': {'name': clientName, 'version': clientVersion},
  };

  // Standard JSON-RPC error codes.
  static const int parseError = -32700;
  static const int invalidRequest = -32600;
  static const int methodNotFound = -32601;
  static const int invalidParams = -32602;
  static const int internalError = -32603;
}

/// A tool as advertised by an MCP server's `tools/list`.
@immutable
class McpToolDescriptor {
  const McpToolDescriptor({
    required this.name,
    required this.description,
    required this.inputSchema,
  });

  factory McpToolDescriptor.fromJson(Map<String, dynamic> json) {
    final rawSchema = json['inputSchema'];
    final schema = rawSchema is Map
        ? Map<String, dynamic>.from(rawSchema)
        : <String, dynamic>{};
    // Normalize to a well-formed JSON Schema object; some servers omit parts.
    schema.putIfAbsent('type', () => 'object');
    schema.putIfAbsent('properties', () => <String, dynamic>{});
    schema.putIfAbsent('required', () => <String>[]);
    return McpToolDescriptor(
      name: (json['name'] as String?)?.trim() ?? '',
      description: (json['description'] as String?)?.trim() ?? '',
      inputSchema: schema,
    );
  }

  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;

  Map<String, dynamic> toJson() => {
    'name': name,
    'description': description,
    'inputSchema': inputSchema,
  };
}

/// Raised when a server answers a request with a JSON-RPC `error` member.
class McpRpcException implements Exception {
  McpRpcException(this.code, this.message);

  final int code;
  final String message;

  @override
  String toString() => 'MCP error $code: $message';
}

/// Flattens an MCP `tools/call` result into the single string the agent loop
/// feeds back to the model.
String flattenToolResult(Map<String, dynamic> result) {
  final isError = result['isError'] == true;
  final content = result['content'];
  final parts = <String>[];

  if (content is List) {
    for (final item in content) {
      if (item is! Map) continue;
      switch (item['type']) {
        case 'text':
          parts.add((item['text'] ?? '').toString());
        case 'image':
          parts.add(
            '[image ${(item['mimeType'] ?? 'image/*')} — '
            '${((item['data'] ?? '') as String).length} base64 chars]',
          );
        case 'resource':
          final resource = item['resource'];
          if (resource is Map) {
            parts.add(
              (resource['text'] ?? '[resource ${resource['uri'] ?? ''}]')
                  .toString(),
            );
          }
        default:
          parts.add(item.toString());
      }
    }
  } else if (result['structuredContent'] != null) {
    parts.add(result['structuredContent'].toString());
  }

  final body = parts.where((p) => p.isNotEmpty).join('\n').trim();
  if (isError) {
    return 'Error: ${body.isEmpty ? 'tool reported a failure' : body}';
  }
  return body.isEmpty ? '(tool returned no content)' : body;
}
