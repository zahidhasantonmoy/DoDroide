import 'dart:async';
import '../../core/security/redactor.dart';
import '../../core/security/secret_guard.dart';
import 'pc_mode_models.dart';

/// Multiplexed event bus powering the Live Mirror WebSocket (`/ws`) (§4).
///
/// - Assigns monotonic sequence numbers to every event.
/// - Retains bounded per-channel backfill buffers:
///   chat (50), logs (100), `terminal:<session>` (200 lines), goal (full state),
///   approvals (pending list), workers (latest), browser (latest).
/// - Computes missed events for `"While you were away"` using `last_seen_seq`.
/// - Redacts secrets via [SecretGuard] before any payload leaves the phone.
class LiveMirrorBus {
  LiveMirrorBus({
    SecretGuard? secretGuard,
    Redactor? redactor,
    this.chatBackfillLimit = 50,
    this.logsBackfillLimit = 100,
    this.terminalBackfillLines = 200,
    this.globalHistoryLimit = 500,
  }) : _secretGuard = secretGuard ?? SecretGuard(),
       _redactor = redactor ?? Redactor();

  final SecretGuard _secretGuard;
  final Redactor _redactor;
  final int chatBackfillLimit;
  final int logsBackfillLimit;
  final int terminalBackfillLines;
  final int globalHistoryLimit;

  final StreamController<MirrorEvent> _controller =
      StreamController<MirrorEvent>.broadcast();
  final List<MirrorEvent> _history = [];
  final List<MirrorEvent> _chatBuffer = [];
  final List<MirrorEvent> _logsBuffer = [];
  final Map<String, List<MirrorEvent>> _terminalBuffers = {};

  MirrorEvent? _latestGoal;
  MirrorEvent? _latestWorkers;
  MirrorEvent? _latestApprovals;
  MirrorEvent? _latestBrowser;
  MirrorEvent? _latestPresence;

  int _seq = 0;

  int get currentSeq => _seq;
  Stream<MirrorEvent> get stream => _controller.stream;

  /// Emits a redacted event on [channel] to all connected Live Mirror viewers.
  MirrorEvent emit({
    required String channel,
    required String type,
    required Map<String, dynamic> payload,
  }) {
    _seq++;
    final sanitized = _sanitizeMap(payload);
    final event = MirrorEvent(
      seq: _seq,
      channel: channel,
      type: type,
      payload: sanitized,
      ts: DateTime.now(),
    );

    _history.add(event);
    if (_history.length > globalHistoryLimit) {
      _history.removeRange(0, _history.length - globalHistoryLimit);
    }

    if (channel == MirrorChannels.chat) {
      _chatBuffer.add(event);
      if (_chatBuffer.length > chatBackfillLimit) {
        _chatBuffer.removeRange(0, _chatBuffer.length - chatBackfillLimit);
      }
    } else if (channel == MirrorChannels.logs) {
      _logsBuffer.add(event);
      if (_logsBuffer.length > logsBackfillLimit) {
        _logsBuffer.removeRange(0, _logsBuffer.length - logsBackfillLimit);
      }
    } else if (channel == MirrorChannels.goal) {
      _latestGoal = event;
    } else if (channel == MirrorChannels.workers) {
      _latestWorkers = event;
    } else if (channel == MirrorChannels.approvals) {
      _latestApprovals = event;
    } else if (channel == MirrorChannels.browser) {
      _latestBrowser = event;
    } else if (channel == MirrorChannels.presence) {
      _latestPresence = event;
    } else if (channel.startsWith('terminal:')) {
      final buf = _terminalBuffers.putIfAbsent(channel, () => <MirrorEvent>[]);
      buf.add(event);
      if (buf.length > terminalBackfillLines) {
        buf.removeRange(0, buf.length - terminalBackfillLines);
      }
    }

    if (!_controller.isClosed) {
      _controller.add(event);
    }
    return event;
  }

  /// Returns ordered backfill events sent immediately when a browser connects (§4).
  List<MirrorEvent> buildBackfill() {
    final out = <MirrorEvent>[
      if (_latestPresence != null) _latestPresence!,
      if (_latestGoal != null) _latestGoal!,
      if (_latestWorkers != null) _latestWorkers!,
      if (_latestApprovals != null) _latestApprovals!,
      if (_latestBrowser != null) _latestBrowser!,
      ..._chatBuffer,
      ..._logsBuffer,
      for (final list in _terminalBuffers.values) ...list,
    ];
    out.sort((a, b) => a.seq.compareTo(b.seq));
    return out;
  }

  /// Returns events strictly after [lastSeenSeq] for `"While you were away"` (§3, §4).
  List<MirrorEvent> missedSince(int lastSeenSeq) {
    if (lastSeenSeq <= 0 || lastSeenSeq >= _seq) return const [];
    return _history.where((e) => e.seq > lastSeenSeq).toList();
  }

  void clearTerminalBuffer(String sessionId) {
    _terminalBuffers.remove(MirrorChannels.terminal(sessionId));
  }

  /// Strips secret keys and redacts secret values recursively before streaming (§2, §7).
  Map<String, dynamic> _sanitizeMap(Map<String, dynamic> input) {
    final out = <String, dynamic>{};
    for (final entry in input.entries) {
      final lowerKey = entry.key.toLowerCase();
      if (lowerKey == 'apikey' ||
          lowerKey == 'api_key' ||
          lowerKey == 'secret' ||
          lowerKey == 'password' ||
          lowerKey == 'token' ||
          lowerKey == 'authorization' ||
          lowerKey == 'credentials') {
        out[entry.key] = '[REDACTED]';
        continue;
      }
      out[entry.key] = _sanitizeValue(entry.value);
    }
    return out;
  }

  dynamic _sanitizeValue(dynamic value) {
    if (value is String) {
      // Preserve base64 data URIs for browser screenshot frames untouched.
      if (value.startsWith('data:image/')) return value;
      return _secretGuard.redact(_redactor.redact(value));
    }
    if (value is Map) {
      return _sanitizeMap(
        value.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    if (value is List) {
      return value.map(_sanitizeValue).toList();
    }
    return value;
  }

  Future<void> dispose() async {
    await _controller.close();
  }
}
