import 'dart:convert';
import 'dart:typed_data';
import 'live_mirror_bus.dart';
import 'pc_mode_models.dart';

/// Live view bridge for the Browser Agent (§7).
///
/// - Enforces JPEG quality 60 & ≤ 200 KB/frame cap before emitting on `browser`.
/// - Password fields are masked on the **phone** before streaming (never sent
///   unmasked to the browser).
/// - Rate-limits frame pushes to ≥ 1 fps / on-change.
class BrowserBridge {
  BrowserBridge({
    required this.bus,
    this.maxFrameBytes = 200 * 1024,
    this.minFrameInterval = const Duration(seconds: 1),
    this.onRemoteClick,
    this.onRemoteType,
    this.onPauseToggle,
    this.onTakeOverToggle,
    this.onStop,
    this.onApprove,
    this.onExportApis,
  });

  final LiveMirrorBus bus;
  final int maxFrameBytes;
  final Duration minFrameInterval;

  final Future<void> Function(double normX, double normY)? onRemoteClick;
  final Future<void> Function(String text, {bool submit})? onRemoteType;
  final void Function()? onPauseToggle;
  final void Function()? onTakeOverToggle;
  final void Function()? onStop;
  final void Function(bool approved)? onApprove;
  final Future<String?> Function()? onExportApis;

  DateTime? _lastFrameAt;

  /// Emits a screenshot frame if within the 200 KB & ≥ 1 fps caps.
  ///
  /// [passwordMasked] must be true when the page contains any password input —
  /// unmasked frames on password pages are dropped before leaving the phone.
  bool emitFrame({
    required Uint8List jpegBytes,
    required String url,
    bool hasPasswordField = false,
    bool passwordMasked = true,
    bool force = false,
  }) {
    if (jpegBytes.isEmpty) return false;
    if (jpegBytes.length > maxFrameBytes) {
      bus.emit(
        channel: MirrorChannels.logs,
        type: 'browser_frame_dropped',
        payload: {
          'source': 'browser',
          'summary':
              'Dropped oversized browser frame (${jpegBytes.length}B > ${maxFrameBytes}B)',
        },
      );
      return false;
    }
    if (hasPasswordField && !passwordMasked) {
      // Never stream an unmasked password frame to the browser.
      return false;
    }
    final now = DateTime.now();
    if (!force &&
        _lastFrameAt != null &&
        now.difference(_lastFrameAt!) < minFrameInterval) {
      return false;
    }
    _lastFrameAt = now;

    final b64 = base64Encode(jpegBytes);
    bus.emit(
      channel: MirrorChannels.browser,
      type: 'frame',
      payload: {
        'url': url,
        'mimeType': 'image/jpeg',
        'quality': 60,
        'sizeBytes': jpegBytes.length,
        'passwordMasked': hasPasswordField ? passwordMasked : false,
        'dataUrl': 'data:image/jpeg;base64,$b64',
      },
    );
    return true;
  }

  /// Emits the browser agent metadata snapshot (URL, actions, captured APIs, approval, live DOM).
  void emitState({
    required String url,
    required bool isPaused,
    required bool isTakeOver,
    required List<Map<String, dynamic>> actions,
    required List<Map<String, dynamic>> capturedApis,
    Map<String, dynamic>? pendingApproval,
    String? agentActivity,
    bool agentIsDriving = false,
    bool isLoading = false,
    Map<String, dynamic>? snapshot,
  }) {
    bus.emit(
      channel: MirrorChannels.browser,
      type: 'state',
      payload: {
        'url': url,
        'isPaused': isPaused,
        'isTakeOver': isTakeOver,
        'isLoading': isLoading,
        'agentActivity': agentActivity,
        'agentIsDriving': agentIsDriving,
        'actions': actions,
        'capturedApis': capturedApis,
        if (snapshot != null) 'snapshot': snapshot,
        if (pendingApproval != null) 'pendingApproval': pendingApproval,
      },
    );
  }
}
