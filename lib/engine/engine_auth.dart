import 'dart:math';
import 'package:shelf/shelf.dart';

/// Cryptographic auth layer protecting DoDroide's loopback 127.0.0.1 engine server.
class EngineAuth {
  EngineAuth(this.token);

  factory EngineAuth.generate() {
    final rng = Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return EngineAuth(hex);
  }

  static const String tokenHeader = 'x-dodroide-token';
  final String token;

  bool isAuthorized(Request request) {
    final host = request.headers['host'] ?? '';
    if (host.isNotEmpty &&
        !host.startsWith('127.0.0.1') &&
        !host.startsWith('localhost')) {
      return false;
    }
    final provided = request.headers[tokenHeader];
    if (provided == null || provided.isEmpty) return false;
    return _constantTimeEquals(provided, token);
  }

  Middleware middleware() {
    return (Handler innerHandler) {
      return (Request request) async {
        if (!isAuthorized(request)) {
          return Response(
            401,
            body:
                '{"error":"unauthorized","message":"Missing or invalid X-DoDroide-Token"}',
            headers: const {'content-type': 'application/json'},
          );
        }
        return innerHandler(request);
      };
    };
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
