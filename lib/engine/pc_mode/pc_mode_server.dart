import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'browser_bridge.dart';
import 'code_bridge.dart';
import 'command_dispatcher.dart';
import 'live_mirror_bus.dart';
import 'pairing_manager.dart';
import 'pc_mode_models.dart';
import 'terminal_bridge.dart';

typedef StaticAssetLoader = Future<List<int>?> Function(String assetPath);
typedef MaskedModelsProvider = Map<String, dynamic> Function();
typedef LogsZipProvider = Future<File?> Function(String goalId);
typedef SnapshotStateProvider = Map<String, dynamic> Function();

/// Embedded WiFi-only HTTP + WebSocket server for PC Mode (Web Remote) (§1–§7).
///
/// - Binds **strictly** to the active WiFi IPv4 interface on port `8718`
///   (never `0.0.0.0` on mobile data).
/// - Unauthenticated requests receive the pairing page ONLY.
/// - Zero API keys or credentialed URLs are ever exposed over HTTP or WS.
/// - Disconnecting a browser never pauses Autopilot; reconnecting replays
///   channel backfill and computes `"While you were away"` missed events.
class PcModeServer {
  PcModeServer({
    required this.pairingManager,
    required this.bus,
    required this.commandDispatcher,
    required this.terminalBridge,
    required this.codeBridge,
    required this.browserBridge,
    this.preferredPort = 8718,
    this.assetLoader,
    this.maskedModelsProvider,
    this.logsZipProvider,
    this.snapshotStateProvider,
    this.i18nProvider,
    this.onPresenceChanged,
  }) {
    _busSub = bus.stream.listen(_broadcastMirrorEvent);
  }

  final PairingManager pairingManager;
  final LiveMirrorBus bus;
  final CommandDispatcher commandDispatcher;
  final TerminalBridge terminalBridge;
  final CodeBridge codeBridge;
  final BrowserBridge browserBridge;
  final int preferredPort;
  final StaticAssetLoader? assetLoader;
  final MaskedModelsProvider? maskedModelsProvider;
  final LogsZipProvider? logsZipProvider;
  final SnapshotStateProvider? snapshotStateProvider;
  final Map<String, String> Function()? i18nProvider;
  final void Function()? onPresenceChanged;

  HttpServer? _server;
  String? _boundIp;
  int? _boundPort;
  String _wifiSsid = '';
  StreamSubscription<MirrorEvent>? _busSub;

  /// Active WebSockets grouped by sessionId so revoking kills them instantly.
  final Map<String, Set<WebSocket>> _socketsBySession = {};

  bool get isRunning => _server != null;
  String? get boundIp => _boundIp;
  int get port => _boundPort ?? preferredPort;
  String get wifiSsid => _wifiSsid;
  String? get serverUrl =>
      (_boundIp != null && _boundPort != null)
      ? 'http://$_boundIp:$_boundPort'
      : null;

  /// Starts the embedded server strictly on [bindIp] (WiFi IPv4, never 0.0.0.0).
  Future<String> start({
    required String bindIp,
    String wifiSsid = '',
    int? overridePort,
  }) async {
    if (bindIp == '0.0.0.0' || bindIp.trim().isEmpty) {
      throw ArgumentError(
        'PC Mode refuses to bind to "$bindIp". Provide an active WiFi IPv4 address.',
      );
    }
    if (_server != null) return serverUrl!;
    _wifiSsid = wifiSsid;
    final targetPort = overridePort ?? preferredPort;
    final addr = InternetAddress(bindIp);
    _server = await HttpServer.bind(addr, targetPort, shared: false);
    _server!.autoCompress = true;
    _boundIp = bindIp;
    _boundPort = _server!.port;
    unawaited(_serveLoop(_server!));
    _emitPresence();
    return serverUrl!;
  }

  /// Closes all sockets for [sessionId] immediately upon revocation (§2).
  Future<void> disconnectSession(String sessionId) async {
    final sockets = _socketsBySession.remove(sessionId);
    if (sockets != null) {
      for (final ws in sockets.toList()) {
        try {
          await ws.close(WebSocketStatus.policyViolation, 'Session revoked');
        } catch (_) {}
      }
    }
    pairingManager.setSessionConnected(sessionId, false);
    _emitPresence();
    onPresenceChanged?.call();
  }

  Future<void> stop() async {
    for (final id in _socketsBySession.keys.toList()) {
      await disconnectSession(id);
    }
    final srv = _server;
    _server = null;
    _boundIp = null;
    _boundPort = null;
    await srv?.close(force: true);
    onPresenceChanged?.call();
  }

  Future<void> dispose() async {
    await _busSub?.cancel();
    _busSub = null;
    await stop();
  }

  Future<void> _serveLoop(HttpServer server) async {
    await for (final req in server) {
      unawaited(_handleRequest(req));
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      final path = req.uri.path;

      // Public pairing endpoints (no token required).
      if (path == '/pair' && req.method == 'GET') {
        await _serveAsset(req, 'assets/web_remote/pair.html', 'text/html');
        return;
      }
      if (path == '/api/pair' && req.method == 'POST') {
        await _handlePairPost(req);
        return;
      }
      if (path == '/favicon.ico' || path == '/favicon.jpg') {
        await _serveAsset(req, 'assets/web_remote/favicon.jpg', 'image/jpeg');
        return;
      }
      if (path == '/styles.css' ||
          path == '/vendor/codemirror.css' ||
          path == '/vendor/xterm.css') {
        await _serveAsset(req, 'assets/web_remote$path', 'text/css');
        return;
      }

      // Token authentication for everything else.
      final token = _extractToken(req);
      final session = pairingManager.validateToken(token);

      if (path == '/ws') {
        if (session == null) {
          req.response.statusCode = HttpStatus.unauthorized;
          req.response.write('Pairing required');
          await req.response.close();
          return;
        }
        await _handleWebSocket(req, session);
        return;
      }

      if (path == '/' || path == '/index.html') {
        if (session == null) {
          await _serveAsset(req, 'assets/web_remote/pair.html', 'text/html');
        } else {
          await _serveAsset(req, 'assets/web_remote/index.html', 'text/html');
        }
        return;
      }

      // Static JS assets allowed only after auth (except pair flow uses inline JS).
      if (session == null) {
        if (path.startsWith('/api/')) {
          await _sendJson(req, HttpStatus.unauthorized, {
            'ok': false,
            'error': 'Pairing required',
          });
        } else {
          await _serveAsset(req, 'assets/web_remote/pair.html', 'text/html');
        }
        return;
      }

      if (path == '/app.js' ||
          path == '/i18n.js' ||
          path == '/icons.js' ||
          path == '/vendor/codemirror.js' ||
          path == '/vendor/xterm.js') {
        await _serveAsset(
          req,
          'assets/web_remote$path',
          'application/javascript',
        );
        return;
      }

      if (path == '/api/state' && req.method == 'GET') {
        final snapshot = snapshotStateProvider?.call() ?? <String, dynamic>{};
        await _sendJson(req, HttpStatus.ok, {
          'ok': true,
          'session': session.toPublicJson(),
          'effectiveViewOnly': pairingManager.isEffectiveViewOnly(session),
          'wifiSsid': _wifiSsid,
          'connectedCount': pairingManager.connectedCount,
          'currentSeq': bus.currentSeq,
          'snapshot': snapshot,
          'i18n': i18nProvider?.call() ?? const <String, String>{},
          'terminalSessions': terminalBridge.listSessions(),
        });
        return;
      }

      if (path == '/api/settings' && req.method == 'GET') {
        final snapshot = snapshotStateProvider?.call() ?? <String, dynamic>{};
        await _sendJson(req, HttpStatus.ok, {
          'ok': true,
          'settings': snapshot['settings'] ?? const <String, dynamic>{},
          'maskedKeys': snapshot['maskedKeys'] ?? const <dynamic>[],
          'pcMode': snapshot['pcMode'] ?? const <String, dynamic>{},
          'settingsAudit': snapshot['settingsAudit'] ?? const <dynamic>[],
        });
        return;
      }

      if (path == '/api/models' && req.method == 'GET') {
        // Strictly masked read-only view — zero API keys or credentialed URLs (§2).
        final masked = maskedModelsProvider?.call() ?? const <String, dynamic>{};
        await _sendJson(req, HttpStatus.ok, {
          'ok': true,
          'readOnly': true,
          ...masked,
        });
        return;
      }

      if (path == '/api/command' && req.method == 'POST') {
        final body = await _readJsonBody(req);
        final action = (body['action'] as String?) ?? '';
        final params = (body['params'] is Map)
            ? Map<String, dynamic>.from(body['params'] as Map)
            : <String, dynamic>{};
        final ack = await commandDispatcher.dispatch(
          session: session,
          action: action,
          params: params,
        );
        final status = ack.ok
            ? HttpStatus.ok
            : (ack.status == 'forbidden'
                  ? HttpStatus.forbidden
                  : (ack.status == 'conflict'
                        ? HttpStatus.conflict
                        : (ack.needsPhoneConfirmation
                              ? HttpStatus.accepted
                              : HttpStatus.badRequest)));
        await _sendJson(req, status, ack.toJson());
        return;
      }

      if (path == '/api/files' && req.method == 'GET') {
        final dir = req.uri.queryParameters['dir'] ?? '';
        try {
          final entries = await codeBridge.listTree(dir: dir);
          await _sendJson(req, HttpStatus.ok, {
            'ok': true,
            'noActiveProject': false,
            'entries': entries,
          });
        } on StateError catch (e) {
          if (e.message.contains('No active project')) {
            await _sendJson(req, HttpStatus.ok, {
              'ok': true,
              'noActiveProject': true,
              'message': e.message,
              'entries': const <dynamic>[],
            });
          } else {
            rethrow;
          }
        }
        return;
      }

      if (path == '/api/files/read' && req.method == 'GET') {
        final rel = req.uri.queryParameters['path'] ?? '';
        final data = await codeBridge.readFile(rel);
        await _sendJson(req, HttpStatus.ok, {'ok': true, ...data});
        return;
      }

      if (path == '/api/files/diff' && req.method == 'POST') {
        final body = await _readJsonBody(req);
        final data = await codeBridge.previewDiff(
          (body['path'] as String?) ?? '',
          (body['content'] as String?) ?? '',
        );
        await _sendJson(req, HttpStatus.ok, {'ok': true, ...data});
        return;
      }

      if (path == '/api/reports/chat.md' && req.method == 'GET') {
        final snapshot = snapshotStateProvider?.call() ?? <String, dynamic>{};
        final msgs = (snapshot['chatMessages'] as List?) ?? const [];
        final md = StringBuffer()
          ..writeln('# DoDroide Chat Session Export')
          ..writeln()
          ..writeln('- **Generated:** `${DateTime.now().toIso8601String()}`')
          ..writeln('- **Messages:** `${msgs.length}`')
          ..writeln();
        for (final m in msgs) {
          if (m is Map) {
            final role = (m['role'] ?? 'assistant').toString().toUpperCase();
            md
              ..writeln('## $role')
              ..writeln()
              ..writeln((m['text'] ?? '').toString())
              ..writeln();
          }
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType(
          'text',
          'markdown',
          charset: 'utf-8',
        );
        req.response.headers.set(
          'Content-Disposition',
          'attachment; filename="dodroide-chat-session.md"',
        );
        req.response.write(md.toString());
        await req.response.close();
        return;
      }

      if (path.startsWith('/api/reports/') && path.endsWith('.md')) {
        final goalId = path
            .substring('/api/reports/'.length, path.length - 3)
            .trim();
        final snapshot = snapshotStateProvider?.call() ?? <String, dynamic>{};
        final goals = (snapshot['goals'] as List?) ?? const [];
        Map<String, dynamic>? found;
        for (final g in goals) {
          if (g is Map && g['id']?.toString() == goalId) {
            found = Map<String, dynamic>.from(g);
            break;
          }
        }
        if (found == null) {
          await _sendJson(req, HttpStatus.notFound, {
            'ok': false,
            'error': 'Goal not found: $goalId',
          });
          return;
        }
        final md = StringBuffer()
          ..writeln('# DoDroide Session Report: ${found['goal'] ?? goalId}')
          ..writeln()
          ..writeln('- **Goal ID:** `$goalId`')
          ..writeln('- **Status:** `${found['status'] ?? 'unknown'}`')
          ..writeln('- **Generated:** `${DateTime.now().toIso8601String()}`');
        if (found['plan'] is List) {
          md.writeln('\n## Plan\n');
          for (final t in (found['plan'] as List)) {
            if (t is Map) {
              md.writeln('- [${t['status'] == 'done' ? 'x' : ' '}] ${t['title']} (`${t['status']}`)');
            }
          }
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('text', 'markdown', charset: 'utf-8');
        req.response.headers.set(
          'Content-Disposition',
          'attachment; filename="$goalId.md"',
        );
        req.response.write(md.toString());
        await req.response.close();
        return;
      }

      if (path.startsWith('/api/logs/') && path.endsWith('/export.zip')) {
        final segs = path.split('/');
        final goalId = segs.length >= 4 ? segs[3] : '';
        final file = await logsZipProvider?.call(goalId);
        if (file == null || !await file.exists()) {
          await _sendJson(req, HttpStatus.notFound, {
            'ok': false,
            'error': 'Logs archive unavailable',
          });
          return;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('application', 'zip');
        req.response.headers.set(
          'Content-Disposition',
          'attachment; filename="$goalId-logs.zip"',
        );
        await req.response.addStream(file.openRead());
        await req.response.close();
        return;
      }

      await _sendJson(req, HttpStatus.notFound, {
        'ok': false,
        'error': 'Not found: $path',
      });
    } on StateError catch (e) {
      final msg = e.message;
      final lower = msg.toLowerCase();
      final status = lower.contains('not found')
          ? HttpStatus.notFound
          : (lower.contains('traversal') || lower.contains('blocked secret')
                ? HttpStatus.forbidden
                : HttpStatus.badRequest);
      try {
        await _sendJson(req, status, {'ok': false, 'error': msg});
      } catch (_) {}
    } catch (e) {
      try {
        await _sendJson(req, HttpStatus.internalServerError, {
          'ok': false,
          'error': e.toString(),
        });
      } catch (_) {}
    }
  }

  Future<void> _handlePairPost(HttpRequest req) async {
    final body = await _readJsonBody(req);
    final code = (body['code'] as String?) ?? '';
    final ua = req.headers.value('user-agent') ?? '';
    final label = body['deviceLabel'] as String?;

    final res = pairingManager.attemptPair(
      submittedCode: code,
      userAgent: ua,
      deviceLabel: label,
    );

    if (!res.ok || res.session == null) {
      final status = res.rateLimited
          ? HttpStatus.tooManyRequests
          : (res.lockedUntil != null
                ? HttpStatus.locked
                : HttpStatus.unauthorized);
      await _sendJson(req, status, {
        'ok': false,
        'error': res.error ?? 'Pairing failed',
        if (res.lockedUntil != null)
          'lockedUntil': res.lockedUntil!.toIso8601String(),
      });
      return;
    }

    req.response.cookies.add(
      Cookie('dodroide_token', res.session!.token)
        ..httpOnly = false
        ..path = '/',
    );
    _emitPresence();
    onPresenceChanged?.call();
    await _sendJson(req, HttpStatus.ok, {
      'ok': true,
      'token': res.session!.token,
      'session': res.session!.toPublicJson(),
    });
  }

  Future<void> _handleWebSocket(
    HttpRequest req,
    PcRemoteSession session,
  ) async {
    final lastSeenSeq =
        int.tryParse(req.uri.queryParameters['last_seen_seq'] ?? '0') ??
        session.lastSeenSeq;
    final ws = await WebSocketTransformer.upgrade(req);
    _socketsBySession.putIfAbsent(session.id, () => <WebSocket>{}).add(ws);
    pairingManager.setSessionConnected(session.id, true);
    _emitPresence();
    onPresenceChanged?.call();

    // Send "While you were away" missed events + full channel backfill (§4).
    final missed = bus.missedSince(lastSeenSeq);
    final backfill = bus.buildBackfill();
    ws.add(
      jsonEncode({
        'type': 'hello',
        'sessionId': session.id,
        'viewOnly': pairingManager.isEffectiveViewOnly(session),
        'currentSeq': bus.currentSeq,
        'missedCount': missed.length,
        'missed': missed.take(50).map((e) => e.toJson()).toList(),
        'backfill': backfill.map((e) => e.toJson()).toList(),
      }),
    );

    ws.listen(
      (raw) async {
        if (raw is! String) return;
        final current = pairingManager.validateToken(session.token);
        if (current == null) {
          await ws.close(WebSocketStatus.policyViolation, 'Session revoked');
          return;
        }
        try {
          final decoded = jsonDecode(raw) as Map<String, dynamic>;
          final msgType = (decoded['type'] as String?) ?? '';
          if (msgType == 'ping') {
            ws.add(jsonEncode({'type': 'pong', 'seq': bus.currentSeq}));
            return;
          }
          if (msgType == 'ack_seq') {
            final seq = (decoded['seq'] as num?)?.toInt() ?? 0;
            pairingManager.updateSessionCursor(current.id, seq);
            return;
          }
          if (msgType == 'command') {
            final action = (decoded['action'] as String?) ?? '';
            final reqId = decoded['reqId'];
            final params = (decoded['params'] is Map)
                ? Map<String, dynamic>.from(decoded['params'] as Map)
                : <String, dynamic>{};
            final ack = await commandDispatcher.dispatch(
              session: current,
              action: action,
              params: params,
            );
            ws.add(
              jsonEncode({
                'type': 'command_ack',
                if (reqId != null) 'reqId': reqId,
                ...ack.toJson(),
              }),
            );
          }
        } catch (e) {
          ws.add(jsonEncode({'type': 'error', 'error': e.toString()}));
        }
      },
      onDone: () {
        final set = _socketsBySession[session.id];
        set?.remove(ws);
        if (set == null || set.isEmpty) {
          _socketsBySession.remove(session.id);
          pairingManager.setSessionConnected(session.id, false);
          _emitPresence();
          onPresenceChanged?.call();
        }
      },
      onError: (_) {},
      cancelOnError: true,
    );
  }

  void _broadcastMirrorEvent(MirrorEvent event) {
    if (_socketsBySession.isEmpty) return;
    final frame = jsonEncode({'type': 'event', 'event': event.toJson()});
    for (final entry in _socketsBySession.entries.toList()) {
      for (final ws in entry.value.toList()) {
        try {
          ws.add(frame);
        } catch (_) {}
      }
    }
  }

  void _emitPresence() {
    bus.emit(
      channel: MirrorChannels.presence,
      type: 'update',
      payload: {
        'connectedCount': pairingManager.connectedCount,
        'wifiSsid': _wifiSsid,
        'sessions': pairingManager.sessions
            .map((s) => s.toPublicJson())
            .toList(),
      },
    );
  }

  String? _extractToken(HttpRequest req) {
    final header = req.headers.value('authorization');
    if (header != null && header.toLowerCase().startsWith('bearer ')) {
      return header.substring(7).trim();
    }
    final custom = req.headers.value('x-dodroide-token');
    if (custom != null && custom.isNotEmpty) return custom.trim();
    final qp = req.uri.queryParameters['token'];
    if (qp != null && qp.isNotEmpty) return qp.trim();
    for (final c in req.cookies) {
      if (c.name == 'dodroide_token' && c.value.isNotEmpty) return c.value;
    }
    return null;
  }

  Future<Map<String, dynamic>> _readJsonBody(HttpRequest req) async {
    final raw = await utf8.decoder.bind(req).join();
    if (raw.trim().isEmpty) return const {};
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : const {};
  }

  Future<void> _sendJson(
    HttpRequest req,
    int statusCode,
    Map<String, dynamic> body,
  ) async {
    req.response.statusCode = statusCode;
    req.response.headers.contentType = ContentType.json;
    req.response.headers.set('Cache-Control', 'no-store');
    req.response.write(jsonEncode(body));
    await req.response.close();
  }

  Future<void> _serveAsset(
    HttpRequest req,
    String assetPath,
    String mimeType,
  ) async {
    List<int>? bytes;
    if (assetLoader != null) {
      bytes = await assetLoader!(assetPath);
    } else {
      try {
        final data = await rootBundle.load(assetPath);
        bytes = data.buffer.asUint8List();
      } catch (_) {
        final f = File(assetPath);
        if (await f.exists()) {
          bytes = await f.readAsBytes();
        }
      }
    }

    if (bytes == null) {
      req.response.statusCode = HttpStatus.notFound;
      req.response.write('Missing bundled asset: $assetPath');
      await req.response.close();
      return;
    }

    final parts = mimeType.split('/');
    req.response.statusCode = HttpStatus.ok;
    req.response.headers.contentType = ContentType(
      parts.first,
      parts.length > 1 ? parts[1] : 'plain',
      charset: 'utf-8',
    );
    req.response.headers.set('Cache-Control', 'no-cache');
    req.response.add(bytes);
    await req.response.close();
  }
}
