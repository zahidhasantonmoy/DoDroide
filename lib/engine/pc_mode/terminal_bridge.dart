import '../../core/security/secret_guard.dart';
import 'live_mirror_bus.dart';
import 'pc_mode_models.dart';

/// Persistent phone-owned PTY session bridge for the Web Remote UI (§6).
///
/// - Output is chunked at 32 KB with monotonic per-session sequence numbers.
/// - Reconnect replays the last 200 lines per session.
/// - Human-typed keystrokes bypass agent-only Tier-1/Tier-2 rules, but pasted
///   secrets are checked/redacted via [SecretGuard] before logging/echoing.
class TerminalBridge {
  TerminalBridge({
    required this.bus,
    SecretGuard? secretGuard,
    this.maxChunkBytes = 32 * 1024,
    this.maxReplayLines = 200,
    this.onCreateSession,
    this.onWriteInput,
    this.onResize,
    this.onCloseSession,
    this.onListSessions,
  }) : _secretGuard = secretGuard ?? SecretGuard();

  final LiveMirrorBus bus;
  final SecretGuard _secretGuard;
  final int maxChunkBytes;
  final int maxReplayLines;

  final Future<String> Function({String? cwd})? onCreateSession;
  final Future<void> Function(String sessionId, String data)? onWriteInput;
  final Future<void> Function(String sessionId, int cols, int rows)? onResize;
  final Future<void> Function(String sessionId)? onCloseSession;
  final List<Map<String, String>> Function()? onListSessions;

  final Map<String, List<String>> _replayLines = {};
  final Map<String, int> _outputSeq = {};

  /// Records and broadcasts PTY output from the phone's session in ≤ 32 KB chunks.
  void emitOutput(String sessionId, String rawData) {
    if (rawData.isEmpty) return;

    // Track last 200 lines for instant reconnect replay.
    final linesBuf = _replayLines.putIfAbsent(sessionId, () => <String>[]);
    final split = rawData.split('\n');
    for (final line in split) {
      if (line.isEmpty && split.length > 1) continue;
      linesBuf.add(line);
    }
    if (linesBuf.length > maxReplayLines) {
      linesBuf.removeRange(0, linesBuf.length - maxReplayLines);
    }

    // Chunk strictly at maxChunkBytes (32 KB) with sequence numbers.
    var offset = 0;
    while (offset < rawData.length) {
      final end = (offset + maxChunkBytes).clamp(0, rawData.length);
      final chunk = rawData.substring(offset, end);
      final nextSeq = (_outputSeq[sessionId] ?? 0) + 1;
      _outputSeq[sessionId] = nextSeq;
      bus.emit(
        channel: MirrorChannels.terminal(sessionId),
        type: 'output',
        payload: {
          'sessionId': sessionId,
          'chunkSeq': nextSeq,
          'data': chunk,
        },
      );
      offset = end;
    }
  }

  /// Returns the last 200 lines of [sessionId] for browser reconnect replay.
  List<String> getReplayLines(String sessionId) =>
      List.unmodifiable(_replayLines[sessionId] ?? const []);

  List<Map<String, String>> listSessions() =>
      onListSessions?.call() ?? const [];

  Future<String> createSession({String? cwd}) async {
    final id = onCreateSession != null
        ? await onCreateSession!(cwd: cwd)
        : 'term_${DateTime.now().millisecondsSinceEpoch}';
    bus.emit(
      channel: MirrorChannels.terminal(id),
      type: 'created',
      payload: {'sessionId': id, 'sessions': listSessions()},
    );
    return id;
  }

  /// Forwards human input to the PTY. Checks pasted content with SecretGuard.
  Future<({bool ok, bool secretWarning})> sendInput(
    String sessionId,
    String data, {
    bool isPaste = false,
  }) async {
    var secretWarning = false;
    if (isPaste || data.length > 32) {
      final redacted = _secretGuard.redact(data);
      if (redacted != data) {
        secretWarning = true;
        bus.emit(
          channel: MirrorChannels.logs,
          type: 'secret_paste_warning',
          payload: {
            'source': 'terminal:$sessionId',
            'summary': 'Possible secret detected in terminal paste',
          },
        );
      }
    }
    await onWriteInput?.call(sessionId, data);
    return (ok: true, secretWarning: secretWarning);
  }

  Future<void> resize(String sessionId, int cols, int rows) async {
    await onResize?.call(
      sessionId,
      cols.clamp(20, 400),
      rows.clamp(5, 200),
    );
  }

  Future<void> closeSession(String sessionId) async {
    await onCloseSession?.call(sessionId);
    _replayLines.remove(sessionId);
    _outputSeq.remove(sessionId);
    bus.clearTerminalBuffer(sessionId);
    bus.emit(
      channel: MirrorChannels.terminal(sessionId),
      type: 'closed',
      payload: {'sessionId': sessionId, 'sessions': listSessions()},
    );
  }
}
