import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Deterministic local loopback mock OpenAI-compatible server for Maestro
/// regression flows (zero real API keys, reproducible responses) (§14).
class MockLlmServer {
  MockLlmServer({this.preferredPort = 0});

  final int preferredPort;
  HttpServer? _server;

  int get port => _server?.port ?? preferredPort;
  String get baseUrl => 'http://127.0.0.1:$port/v1';

  Future<void> start() async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, preferredPort);
    unawaited(_serve(_server!));
  }

  Future<void> _serve(HttpServer server) async {
    await for (final req in server) {
      if (req.uri.path.endsWith('/models')) {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'data': [
            {'id': 'mock-fast'},
            {'id': 'mock-strong'},
          ],
        }));
      } else {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'id': 'mock_cmp_1',
          'choices': [
            {
              'index': 0,
              'message': {
                'role': 'assistant',
                'content': 'Mock deterministic response OK.',
              },
              'finish_reason': 'stop',
            },
          ],
          'usage': {
            'prompt_tokens': 24,
            'completion_tokens': 12,
          },
        }));
      }
      await req.response.close();
    }
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    await s?.close(force: true);
  }
}
