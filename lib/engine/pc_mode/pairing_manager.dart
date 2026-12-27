import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'pc_mode_models.dart';

/// Manages 6-digit Pairing Code, QR payload, token issuance, session revoke,
/// rate limiting (10 attempts/min), and 5-minute lockout after 5 failures (§2).
class PairingManager {
  PairingManager({
    this.maxAttemptsPerMinute = 10,
    this.maxFailuresBeforeLock = 5,
    this.lockDuration = const Duration(minutes: 5),
    this.globalViewOnly = false,
    DateTime Function()? clock,
    void Function(String sessionId)? onSessionRevoked,
  }) : _clock = clock ?? DateTime.now,
       _onSessionRevoked = onSessionRevoked {
    regenerateCode();
  }

  final int maxAttemptsPerMinute;
  final int maxFailuresBeforeLock;
  final Duration lockDuration;
  final DateTime Function() _clock;
  final void Function(String sessionId)? _onSessionRevoked;

  bool globalViewOnly;
  String _pairingCode = '';
  DateTime? _lockedUntil;
  int _consecutiveFailures = 0;
  final List<DateTime> _recentAttempts = [];
  final Map<String, PcRemoteSession> _sessionsById = {};
  final Map<String, String> _sessionIdByToken = {};
  final Random _rng = Random.secure();

  String get pairingCode => _pairingCode;
  DateTime? get lockedUntil =>
      (_lockedUntil != null && _lockedUntil!.isAfter(_clock()))
      ? _lockedUntil
      : null;
  bool get isLocked => lockedUntil != null;
  int get consecutiveFailures => _consecutiveFailures;

  List<PcRemoteSession> get sessions =>
      _sessionsById.values.toList()
        ..sort((a, b) => b.lastSeenAt.compareTo(a.lastSeenAt));

  int get connectedCount =>
      _sessionsById.values.where((s) => s.connected).length;

  /// Generates a fresh 6-digit Pairing Code.
  String regenerateCode() {
    final code = _rng.nextInt(1000000).toString().padLeft(6, '0');
    _pairingCode = code;
    return code;
  }

  /// QR URL encoding `http://<ip>:<port>/pair?code=XXXXXX` (§2).
  String buildPairingUrl({required String ip, required int port}) =>
      'http://$ip:$port/pair?code=$_pairingCode';

  /// Restores persisted sessions on app restart.
  void restoreSessions(List<PcRemoteSession> restored) {
    _sessionsById.clear();
    _sessionIdByToken.clear();
    for (final s in restored) {
      if (s.id.isEmpty || s.token.isEmpty) continue;
      _sessionsById[s.id] = s.copyWith(connected: false);
      _sessionIdByToken[s.token] = s.id;
    }
  }

  /// Attempts to pair a browser using a 6-digit Pairing Code.
  PairingResult attemptPair({
    required String submittedCode,
    required String userAgent,
    String? deviceLabel,
  }) {
    final now = _clock();

    if (_lockedUntil != null && _lockedUntil!.isAfter(now)) {
      final remSec = _lockedUntil!.difference(now).inSeconds.clamp(1, 3600);
      return PairingResult(
        ok: false,
        error: 'Pairing locked after too many failed attempts. Retry in ${remSec}s.',
        lockedUntil: _lockedUntil,
      );
    }
    if (_lockedUntil != null && !_lockedUntil!.isAfter(now)) {
      _lockedUntil = null;
      _consecutiveFailures = 0;
    }

    // Prune rate-limit window (1 minute).
    final cutoff = now.subtract(const Duration(minutes: 1));
    _recentAttempts.removeWhere((t) => t.isBefore(cutoff));
    if (_recentAttempts.length >= maxAttemptsPerMinute) {
      return const PairingResult(
        ok: false,
        rateLimited: true,
        error: 'Too many pairing attempts (max 10/min). Please wait.',
      );
    }
    _recentAttempts.add(now);

    final cleaned = submittedCode.replaceAll(RegExp(r'\s+'), '');
    if (cleaned.length != 6 || !_constantTimeEquals(cleaned, _pairingCode)) {
      _consecutiveFailures++;
      if (_consecutiveFailures >= maxFailuresBeforeLock) {
        _lockedUntil = now.add(lockDuration);
        return PairingResult(
          ok: false,
          error:
              'Too many failed attempts. Pairing locked for ${lockDuration.inMinutes} minutes.',
          lockedUntil: _lockedUntil,
        );
      }
      final left = maxFailuresBeforeLock - _consecutiveFailures;
      return PairingResult(
        ok: false,
        error: 'Invalid Pairing Code ($left attempt(s) remaining).',
      );
    }

    // Success: reset failure counter & issue unique session token.
    _consecutiveFailures = 0;
    _lockedUntil = null;
    final tokenBytes = List<int>.generate(32, (_) => _rng.nextInt(256));
    final token = base64UrlEncode(tokenBytes).replaceAll('=', '');
    final id = 'sess_${now.millisecondsSinceEpoch}_${_rng.nextInt(9999)}';
    final label = (deviceLabel != null && deviceLabel.trim().isNotEmpty)
        ? deviceLabel.trim()
        : _deriveDeviceLabel(userAgent);

    final session = PcRemoteSession(
      id: id,
      token: token,
      deviceLabel: label,
      userAgent: userAgent,
      createdAt: now,
      lastSeenAt: now,
      viewOnly: globalViewOnly,
      connected: false,
    );
    _sessionsById[id] = session;
    _sessionIdByToken[token] = id;
    return PairingResult(ok: true, session: session);
  }

  /// Validates a session token and updates `lastSeenAt`.
  PcRemoteSession? validateToken(String? token) {
    if (token == null || token.isEmpty) return null;
    final id = _sessionIdByToken[token];
    if (id == null) return null;
    final current = _sessionsById[id];
    if (current == null) return null;
    final updated = current.copyWith(lastSeenAt: _clock());
    _sessionsById[id] = updated;
    return updated;
  }

  bool isEffectiveViewOnly(PcRemoteSession session) =>
      globalViewOnly || session.viewOnly;

  void setSessionConnected(String sessionId, bool connected) {
    final s = _sessionsById[sessionId];
    if (s == null) return;
    _sessionsById[sessionId] = s.copyWith(
      connected: connected,
      lastSeenAt: _clock(),
    );
  }

  void setSessionViewOnly(String sessionId, bool viewOnly) {
    final s = _sessionsById[sessionId];
    if (s == null) return;
    _sessionsById[sessionId] = s.copyWith(viewOnly: viewOnly);
  }

  void updateSessionCursor(String sessionId, int seq) {
    final s = _sessionsById[sessionId];
    if (s == null || seq <= s.lastSeenSeq) return;
    _sessionsById[sessionId] = s.copyWith(
      lastSeenSeq: seq,
      lastSeenAt: _clock(),
    );
  }

  bool revokeSession(String sessionId) {
    final removed = _sessionsById.remove(sessionId);
    if (removed == null) return false;
    _sessionIdByToken.remove(removed.token);
    _onSessionRevoked?.call(sessionId);
    return true;
  }

  int revokeAll() {
    final ids = _sessionsById.keys.toList();
    for (final id in ids) {
      revokeSession(id);
    }
    return ids.length;
  }

  bool _constantTimeEquals(String a, String b) {
    final ha = sha256.convert(utf8.encode(a)).bytes;
    final hb = sha256.convert(utf8.encode(b)).bytes;
    if (ha.length != hb.length) return false;
    var diff = 0;
    for (var i = 0; i < ha.length; i++) {
      diff |= ha[i] ^ hb[i];
    }
    return diff == 0;
  }

  String _deriveDeviceLabel(String ua) {
    final lower = ua.toLowerCase();
    final os = lower.contains('windows')
        ? 'Windows'
        : lower.contains('mac os')
        ? 'macOS'
        : lower.contains('linux')
        ? 'Linux'
        : lower.contains('android')
        ? 'Android'
        : lower.contains('iphone') || lower.contains('ipad')
        ? 'iOS'
        : 'Device';
    final browser = lower.contains('edg/')
        ? 'Edge'
        : lower.contains('chrome/')
        ? 'Chrome'
        : lower.contains('firefox/')
        ? 'Firefox'
        : lower.contains('safari/')
        ? 'Safari'
        : 'Browser';
    return '$browser · $os';
  }
}
