import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_alert_center.dart';
import '../../core/performance/low_ram_profile.dart';
import '../../engine/engine_controller.dart';
import '../config/config_repository.dart';
import '../projects/projects_controller.dart';
import '../storage/storage_repository.dart';
import 'browser_models.dart';

class BrowserController extends Notifier<BrowserState> {
  static const int maxCapturedApis = 200;
  static final RegExp _staticAssetRe = RegExp(
    r'\.(png|jpe?g|gif|webp|svg|ico|css|woff2?|ttf|mp4|webm)(\?|$)',
    caseSensitive: false,
  );

  int _actionSeq = 0;
  int _apiSeq = 0;
  Completer<bool>? _approvalCompleter;

  @override
  BrowserState build() {
    ref.onDispose(() {
      if (_approvalCompleter != null && !_approvalCompleter!.isCompleted) {
        _approvalCompleter!.complete(false);
      }
    });
    final defaultLight = ref
        .read(deviceProfileProvider)
        .defaultBrowserLightMode;
    return BrowserState(lightMode: defaultLight);
  }

  bool isUrlAllowed(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(
      trimmed.contains('://') ? trimmed : 'https://$trimmed',
    );
    if (uri == null) return false;
    if (uri.scheme != 'https' && uri.scheme != 'http') return false;
    return uri.host.isNotEmpty;
  }

  String normalizeUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    return trimmed.contains('://') ? trimmed : 'https://$trimmed';
  }

  void openUrl(String rawUrl) {
    if (!isUrlAllowed(rawUrl)) {
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.browser,
            severity: ErrorSeverity.warning,
            title: 'Blocked URL',
            message:
                'Only http:// and https:// URLs are allowed in Browser Agent.',
            code: 'URL_BLOCKED',
          );
      return;
    }
    final normalized = normalizeUrl(rawUrl);
    state = state.copyWith(
      currentUrl: normalized,
      isLoading: true,
      webViewSpawned: true,
      rendererCrashed: false,
    );
    recordAction(BrowserActionKind.open, normalized);
  }

  void setLoading(bool loading) {
    state = state.copyWith(isLoading: loading);
  }

  void toggleLightMode() {
    state = state.copyWith(lightMode: !state.lightMode);
  }

  void toggleDesktopMode() {
    state = state.copyWith(desktopMode: !state.desktopMode);
  }

  void toggleApiCapture() {
    state = state.copyWith(apiCaptureEnabled: !state.apiCaptureEnabled);
  }

  /// Silently updates the displayed URL when the user clicks links inside WebView.
  void syncPageUrl(String url) {
    if (url.isEmpty || url == state.currentUrl) return;
    if (!isUrlAllowed(url)) return;
    state = state.copyWith(currentUrl: url);
  }

  /// Guards against injecting JS XHR/fetch wrappers on auth or human-verification domains
  /// (e.g. Cloudflare Turnstile, Google OAuth, hCaptcha, reCAPTCHA) so browsing stays natural.
  bool shouldInjectApiCapture(String url) {
    if (!state.apiCaptureEnabled || state.isTakeOver) return false;
    final lower = url.toLowerCase();
    const sensitiveTokens = [
      'challenges.cloudflare.com',
      'turnstile',
      'accounts.google.com',
      'hcaptcha.com',
      'recaptcha.net',
      'auth0.com',
    ];
    for (final token in sensitiveTokens) {
      if (lower.contains(token)) return false;
    }
    return true;
  }

  void togglePause() {
    state = state.copyWith(isPaused: !state.isPaused);
  }

  void toggleTakeOver() {
    state = state.copyWith(isTakeOver: !state.isTakeOver);
  }

  void stopSession() {
    resolveApproval(false);
    state = state.copyWith(isLoading: false, isPaused: true);
  }

  void toggleCookieIsolation() {
    state = state.copyWith(
      projectIsolatedCookies: !state.projectIsolatedCookies,
    );
  }

  void recordAction(
    BrowserActionKind kind,
    String target, {
    String? value,
    bool isPassword = false,
    String status = 'done',
  }) {
    _actionSeq++;
    final step = BrowserActionStep(
      id: 'act_$_actionSeq',
      kind: kind,
      target: target,
      value: isPassword ? null : value,
      isPassword: isPassword,
      timestamp: DateTime.now(),
      status: status,
    );
    final updated = [step, ...state.actions];
    if (updated.length > 200) {
      updated.removeRange(200, updated.length);
    }
    state = state.copyWith(actions: updated);
  }

  /// Reports what the agent is doing, for the live activity banner.
  ///
  /// Called at the start of every browser tool so the user can watch the run
  /// in real time instead of inferring it from the action log afterwards.
  void setAgentActivity(String? activity, {bool driving = true}) {
    state = state.copyWith(
      agentActivity: activity,
      clearAgentActivity: activity == null,
      agentIsDriving: driving && activity != null,
    );
  }

  /// Marks the agent idle and clears the banner.
  void clearAgentActivity() {
    state = state.copyWith(clearAgentActivity: true, agentIsDriving: false);
  }

  /// Stores the latest distilled DOM snapshot for live Web Desktop mirroring.
  void updateSnapshot(Map<String, dynamic> snapshot) {
    state = state.copyWith(lastSnapshot: snapshot);
  }

  /// Requests explicit user confirmation before any form submit or login.
  Future<bool> requestApproval({
    required BrowserActionKind kind,
    required String url,
    required String summary,
  }) async {
    final id = 'bapr_${DateTime.now().millisecondsSinceEpoch}';
    final comp = Completer<bool>();
    _approvalCompleter = comp;
    state = state.copyWith(
      pendingApproval: BrowserApprovalRequest(
        id: id,
        kind: kind,
        url: url,
        summary: summary,
      ),
    );
    // Honours background.notifyOnApproval; the in-app card is unaffected.
    if (ref.read(notificationPrefsProvider).notifyOnApproval) {
      await ref
          .read(backgroundChannelProvider)
          .showApprovalNotification(
            approvalId: id,
            title: 'Browser approval: ${kind.name}',
            detail: summary,
          );
    }
    return comp.future;
  }

  void resolveApproval(bool approved) {
    final comp = _approvalCompleter;
    _approvalCompleter = null;
    state = state.copyWith(clearApproval: true);
    if (comp != null && !comp.isCompleted) {
      comp.complete(approved);
    }
  }

  void ingestApiJson(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      recordCapturedApi(
        method: (decoded['method'] as String?) ?? 'GET',
        url: (decoded['url'] as String?) ?? '',
        status: (decoded['status'] as int?) ?? 0,
        durationMs: (decoded['durationMs'] as int?) ?? 0,
        contentType: (decoded['contentType'] as String?) ?? '',
        responsePreview: decoded['responsePreview'] as String?,
      );
    } catch (_) {}
  }

  /// Adds an intercepted API call to the bounded 200-entry ring buffer, filtering static noise.
  void recordCapturedApi({
    required String method,
    required String url,
    required int status,
    int durationMs = 0,
    String contentType = 'application/json',
    String? requestPreview,
    String? responsePreview,
  }) {
    if (url.isEmpty || _staticAssetRe.hasMatch(url)) return;
    _apiSeq++;
    final entry = CapturedApiEntry(
      id: 'api_$_apiSeq',
      method: method.toUpperCase(),
      url: url,
      status: status,
      durationMs: durationMs,
      contentType: contentType,
      requestPreview: requestPreview,
      responsePreview: responsePreview,
      capturedAt: DateTime.now(),
    );
    final updated = [entry, ...state.capturedApis];
    if (updated.length > maxCapturedApis) {
      updated.removeRange(maxCapturedApis, updated.length);
    }
    state = state.copyWith(capturedApis: updated);
  }

  void clearCapturedApis() {
    state = state.copyWith(capturedApis: const []);
  }

  String buildApiDocJson() {
    return const JsonEncoder.withIndent('  ').convert({
      'schema': 'dodroide-api-doc-v1',
      'generatedAt': DateTime.now().toIso8601String(),
      'basePage': state.currentUrl,
      'count': state.capturedApis.length,
      'endpoints': state.capturedApis.map((e) => e.toJson()).toList(),
    });
  }

  Future<String?> exportCapturedApisToProject() async {
    try {
      final storage = await ref.read(storageControllerProvider.future);
      final backend = ref
          .read(storageRepositoryProvider)
          .activeBackendFor(storage);
      final proj = ref
          .read(projectsControllerProvider)
          .valueOrNull
          ?.activeProject;
      final prefix = (proj != null && !proj.isExternal) ? '${proj.path}/' : '';
      final outPath = '$prefix.codingagent/artifacts/api-doc.json';
      await backend.writeText(outPath, '${buildApiDocJson()}\n');
      return outPath;
    } catch (e, st) {
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.browser,
            severity: ErrorSeverity.error,
            title: 'Failed to export api-doc.json',
            message: e.toString(),
            technicalDetails: st.toString(),
          );
      return null;
    }
  }

  void handleRendererCrash() {
    state = state.copyWith(rendererCrashed: true, isLoading: false);
    ref
        .read(errorAlertCenterProvider.notifier)
        .report(
          category: ErrorCategory.browser,
          severity: ErrorSeverity.warning,
          title: 'WebView renderer recovered',
          message:
              'The browser page process crashed, but DoDroide stayed running. Tap Reload to continue.',
          code: 'WEBVIEW_CRASH',
        );
  }
}

final browserControllerProvider =
    NotifierProvider<BrowserController, BrowserState>(BrowserController.new);
