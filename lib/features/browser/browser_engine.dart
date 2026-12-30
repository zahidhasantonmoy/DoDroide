import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import '../../engine/permission_evaluator.dart';
import '../config/config_models.dart';
import '../config/config_repository.dart';
import 'browser_controller.dart';
import 'browser_models.dart';
import 'browser_scripts.dart';
import 'browser_risk.dart';

@immutable
class BrowserSnapshot {
  const BrowserSnapshot({
    required this.url,
    required this.title,
    this.blocker,
    this.elements = const [],
    this.visibleText = '',
  });

  final String url;
  final String title;
  final String? blocker; // captcha | login | otp | payment
  final List<Map<String, dynamic>> elements;
  final String visibleText;

  bool get hasBlocker => blocker != null && blocker!.isNotEmpty;

  String toCompactText() {
    final buf = StringBuffer()
      ..writeln('URL: $url')
      ..writeln('Title: $title');
    if (hasBlocker) {
      buf.writeln('BLOCKER: $blocker (pause and ask user to Take over)');
    }
    if (elements.isNotEmpty) {
      buf.writeln('Interactive elements:');
      for (final el in elements.take(35)) {
        final ref = el['ref'];
        final tag = el['tag'];
        final label = el['label'] ?? '';
        final href = el['href'];
        final val = el['value'];
        buf.write('[$ref] <$tag> "$label"');
        if (val != null && val.toString().isNotEmpty) buf.write(' val="$val"');
        if (href != null && href.toString().isNotEmpty) buf.write(' -> $href');
        buf.writeln();
      }
    }
    if (visibleText.isNotEmpty) {
      final snippet = visibleText.length > 500
          ? '${visibleText.substring(0, 500)}…'
          : visibleText;
      buf.writeln('Visible text: $snippet');
    }
    return buf.toString().trim();
  }
}

/// Abstract automation driver for the persistent in-app WebView (or test fake).
abstract class BrowserAutomationDriver {
  Future<BrowserSnapshot> open(String url);
  Future<BrowserSnapshot> snapshot();
  Future<BrowserSnapshot> click({int? ref, String? selector, String? text});
  Future<BrowserSnapshot> type({
    int? ref,
    String? selector,
    required String text,
    bool submit = false,
  });
  Future<BrowserSnapshot> pressKey(String key);
  Future<BrowserSnapshot> scroll({String direction = 'down', int pixels = 600});
  Future<String> extract({String? query});
}

/// Provider-owned persistent Android WebView session that stays alive across tab
/// switches so the Browser Agent can execute multi-step loops without relaunching.
class BrowserEngine implements BrowserAutomationDriver {
  BrowserEngine(this._ref);

  static const String mobileChromeUa =
      'Mozilla/5.0 (Linux; Android 14; K) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.6778.135 Mobile Safari/537.36';
  static const String desktopChromeUa =
      'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.6778.135 Safari/537.36';

  final Ref _ref;
  WebViewController? _webCtrl;
  Completer<void>? _loadCompleter;
  bool _disposed = false;

  bool get supportsNativeWebView =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  WebViewController? get controller {
    if (!supportsNativeWebView || _disposed) return null;
    return _ensureController();
  }

  void dispose() {
    _disposed = true;
    final comp = _loadCompleter;
    _loadCompleter = null;
    if (comp != null && !comp.isCompleted) {
      comp.complete();
    }
    _webCtrl = null;
  }

  WebViewController? _ensureController() {
    if (!supportsNativeWebView || _disposed) return null;
    if (_webCtrl != null) return _webCtrl;

    final state = _ref.read(browserControllerProvider);
    late final WebViewController ctrl;
    try {
      ctrl = WebViewController();
    } catch (_) {
      return null;
    }

    ctrl
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(state.desktopMode ? desktopChromeUa : mobileChromeUa)
      ..addJavaScriptChannel(
        'DoDroideApiChannel',
        onMessageReceived: (msg) {
          if (_disposed) return;
          _ref
              .read(browserControllerProvider.notifier)
              .ingestApiJson(msg.message);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (_disposed) return;
            _ref.read(browserControllerProvider.notifier).setLoading(true);
          },
          onUrlChange: (change) {
            if (_disposed) return;
            final url = change.url;
            if (url != null && url.isNotEmpty) {
              _ref.read(browserControllerProvider.notifier).syncPageUrl(url);
            }
          },
          onPageFinished: (url) async {
            if (_disposed) return;
            final notifier = _ref.read(browserControllerProvider.notifier);
            notifier.setLoading(false);
            notifier.syncPageUrl(url);
            final comp = _loadCompleter;
            if (comp != null && !comp.isCompleted) {
              comp.complete();
            }
            if (notifier.shouldInjectApiCapture(url)) {
              try {
                await _webCtrl?.runJavaScript(BrowserScripts.apiInterceptorJs);
              } catch (_) {}
            }
            if (_disposed) return;
            if (_ref.read(browserControllerProvider).lightMode) {
              try {
                await _webCtrl?.runJavaScript(BrowserScripts.lightModeCssJs);
              } catch (_) {}
            }
          },
          onNavigationRequest: (req) {
            if (_disposed) return NavigationDecision.navigate;
            if (!_ref
                .read(browserControllerProvider.notifier)
                .isUrlAllowed(req.url)) {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onWebResourceError: (_) {
            if (_disposed) return;
            _ref.read(browserControllerProvider.notifier).setLoading(false);
            final comp = _loadCompleter;
            if (comp != null && !comp.isCompleted) {
              comp.complete();
            }
          },
        ),
      );

    final platformCtrl = ctrl.platform;
    if (platformCtrl is AndroidWebViewController) {
      platformCtrl.setMediaPlaybackRequiresUserGesture(false);
      final cookieManager = AndroidWebViewCookieManager(
        const PlatformWebViewCookieManagerCreationParams(),
      );
      cookieManager.setAcceptThirdPartyCookies(platformCtrl, true);
    }

    _webCtrl = ctrl;
    return ctrl;
  }

  Future<void> applyDesktopMode(bool desktop) async {
    final ctrl = _webCtrl;
    if (ctrl == null) return;
    await ctrl.setUserAgent(desktop ? desktopChromeUa : mobileChromeUa);
    await ctrl.reload();
  }

  Future<void> _waitForLoad({int timeoutSec = 12}) async {
    final comp = _loadCompleter;
    if (comp != null && !comp.isCompleted) {
      try {
        await comp.future.timeout(Duration(seconds: timeoutSec));
      } catch (_) {}
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }

  String _decodeJsString(Object? raw) {
    if (raw == null) return '';
    final str = raw.toString();
    if (str.startsWith('"') && str.endsWith('"')) {
      try {
        return jsonDecode(str).toString();
      } catch (_) {
        return str;
      }
    }
    return str;
  }

  @override
  Future<BrowserSnapshot> open(String rawUrl) async {
    _assertAgentMayDrive('Navigating');
    final notifier = _ref.read(browserControllerProvider.notifier);
    final url = notifier.normalizeUrl(rawUrl);
    notifier.openUrl(url);

    final ctrl = _ensureController();
    if (ctrl == null) {
      return BrowserSnapshot(
        url: url,
        title: 'WebView unavailable on this platform',
        visibleText:
            'Browser automation requires Android WebView. URL queued: $url',
      );
    }

    _loadCompleter = Completer<void>();
    await ctrl.loadRequest(Uri.parse(url));
    await _waitForLoad();
    return snapshot();
  }

  @override
  Future<BrowserSnapshot> snapshot() async {
    final ctrl = _ensureController();
    final currentUrl = _ref.read(browserControllerProvider).currentUrl;
    if (ctrl == null) {
      return BrowserSnapshot(url: currentUrl, title: '');
    }
    try {
      final raw = await ctrl.runJavaScriptReturningResult(
        BrowserScripts.domDistillerJs,
      );
      final jsonStr = _decodeJsString(raw);
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      final rawEls = (decoded['elements'] as List<dynamic>?) ?? const [];
      final elements = rawEls
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final snap = BrowserSnapshot(
        url: (decoded['url'] as String?) ?? currentUrl,
        title: (decoded['title'] as String?) ?? '',
        blocker: decoded['blocker'] as String?,
        elements: elements,
        visibleText: (decoded['visibleText'] as String?) ?? '',
      );
      _ref.read(browserControllerProvider.notifier).updateSnapshot({
        'url': snap.url,
        'title': snap.title,
        if (snap.blocker != null) 'blocker': snap.blocker,
        'elements': elements.take(40).toList(),
        'visibleText': snap.visibleText.length > 1500
            ? '${snap.visibleText.substring(0, 1500)}…'
            : snap.visibleText,
        'updatedAt': DateTime.now().toIso8601String(),
      });
      return snap;
    } catch (e) {
      return BrowserSnapshot(
        url: currentUrl,
        title: '',
        visibleText: 'Snapshot error: $e',
      );
    }
  }

  /// Refuses an agent action while the user holds the browser.
  ///
  /// `isTakeOver` and `isPaused` were UI-only flags that no code read, so
  /// "Take over" and "Pause" looked like controls while the agent kept
  /// driving. Read-only tools (snapshot, extract) are deliberately still
  /// allowed, so the agent can describe the page it is not permitted to touch.
  void _assertAgentMayDrive(String action) {
    final state = _ref.read(browserControllerProvider);
    if (state.isTakeOver) {
      throw StateError(
        'The user has taken over the browser. $action is blocked until they '
        'hand control back. Use browser_snapshot to read the page instead.',
      );
    }
    if (state.isPaused) {
      throw StateError(
        'The browser session is paused. $action is blocked until the user '
        'resumes it.',
      );
    }
  }

  /// Inspects and highlights a click target, then resolves it against
  /// `permissions.json`.
  ///
  /// Risk maps onto the `browser_login` / `browser_payment` /
  /// `browser_delete_account` keys that have always shipped in the config, so
  /// those entries finally govern something. A `deny` refuses outright; an
  /// `ask` goes to the same approval card that form submits use.
  Future<({bool allowed, String reason})> _gateClick(
    WebViewController ctrl, {
    int? ref,
    String? selector,
    String? text,
    required String targetDesc,
  }) async {
    ElementDescriptor element;
    try {
      final raw = await ctrl.runJavaScriptReturningResult(
        BrowserScripts.inspectAndHighlightJs(
          ref: ref,
          selector: selector,
          text: text,
          badge: 'Agent · click',
        ),
      );
      final decoded =
          jsonDecode(_decodeJsString(raw)) as Map<String, dynamic>? ??
          const <String, dynamic>{};
      if (decoded['ok'] != true) {
        // Element not found: let the click itself produce the real error.
        return (allowed: true, reason: '');
      }
      element = ElementDescriptor.fromJson(
        (decoded['element'] as Map?)?.cast<String, dynamic>() ?? const {},
      );
    } catch (_) {
      // Never fail a click because inspection failed; the permission gate
      // below is the safety net, not this round trip.
      return (allowed: true, reason: '');
    }

    const classifier = BrowserRiskClassifier();
    final risk = classifier.classify(element);
    if (risk == BrowserRisk.safe) return (allowed: true, reason: '');

    final summary = classifier.describe(element, risk);
    _ref
        .read(browserControllerProvider.notifier)
        .setAgentActivity('${risk.label}: $summary');

    final decision = _evaluateBrowserRisk(risk);
    if (decision == ToolPermissionDecision.allow) {
      return (allowed: true, reason: '');
    }
    if (decision == ToolPermissionDecision.deny) {
      return (
        allowed: false,
        reason:
            'Blocked by permissions.json (${risk.permissionKey}: deny). '
            '$summary. Ask the user to change that rule to "ask" if this is '
            'intended.',
      );
    }

    final approved = await _ref
        .read(browserControllerProvider.notifier)
        .requestApproval(
          kind: switch (risk) {
            BrowserRisk.auth => BrowserActionKind.login,
            _ => BrowserActionKind.submit,
          },
          url: _ref.read(browserControllerProvider).currentUrl,
          summary: summary,
        );
    return approved
        ? (allowed: true, reason: '')
        : (
            allowed: false,
            reason: 'User denied: $summary (${risk.permissionKey}).',
          );
  }

  /// Highlights a field before typing, and gates a submit that carries
  /// credentials. Typing alone is never gated — only the submit is.
  Future<({bool allowed, String reason})> _gateType(
    WebViewController ctrl, {
    int? ref,
    String? selector,
    required bool submit,
  }) async {
    ElementDescriptor element;
    try {
      final raw = await ctrl.runJavaScriptReturningResult(
        BrowserScripts.inspectAndHighlightJs(
          ref: ref,
          selector: selector,
          badge: submit ? 'Agent · fill + submit' : 'Agent · type',
        ),
      );
      final decoded =
          jsonDecode(_decodeJsString(raw)) as Map<String, dynamic>? ??
          const <String, dynamic>{};
      if (decoded['ok'] != true) return (allowed: true, reason: '');
      element = ElementDescriptor.fromJson(
        (decoded['element'] as Map?)?.cast<String, dynamic>() ?? const {},
      );
    } catch (_) {
      return (allowed: true, reason: '');
    }

    if (!submit) return (allowed: true, reason: '');

    const classifier = BrowserRiskClassifier();
    // A submit into a form with a password field is a login whatever the
    // button text says; otherwise fall back to the generic submit rule.
    final risk = element.hasPasswordField
        ? BrowserRisk.auth
        : classifier.classify(element);
    final key = risk == BrowserRisk.safe ? 'browser_submit' : risk.permissionKey;
    final summary = risk == BrowserRisk.safe
        ? 'Submit the form on this page'
        : classifier.describe(element, risk);

    final decision = _evaluateBrowserRiskKey(key);
    if (decision == ToolPermissionDecision.allow) {
      return (allowed: true, reason: '');
    }
    if (decision == ToolPermissionDecision.deny) {
      return (
        allowed: false,
        reason: 'Blocked by permissions.json ($key: deny). $summary.',
      );
    }

    final approved = await _ref
        .read(browserControllerProvider.notifier)
        .requestApproval(
          kind: risk == BrowserRisk.auth
              ? BrowserActionKind.login
              : BrowserActionKind.submit,
          url: _ref.read(browserControllerProvider).currentUrl,
          summary: summary,
        );
    return approved
        ? (allowed: true, reason: '')
        : (allowed: false, reason: 'User denied: $summary ($key).');
  }

  ToolPermissionDecision _evaluateBrowserRisk(BrowserRisk risk) =>
      _evaluateBrowserRiskKey(risk.permissionKey);

  ToolPermissionDecision _evaluateBrowserRiskKey(String key) {
    final bundle = _ref.read(configControllerProvider).valueOrNull;
    final perms =
        bundle?.lastGoodMaps[ConfigFileKind.permissions] ??
        ConfigDefaults.permissionsConfig();
    final evaluator = PermissionEvaluator.fromConfig(perms);
    return evaluator.evaluate(key, const {});
  }

  @override
  Future<BrowserSnapshot> click({
    int? ref,
    String? selector,
    String? text,
  }) async {
    _assertAgentMayDrive('Clicking');
    final notifier = _ref.read(browserControllerProvider.notifier);
    final targetDesc =
        text ?? selector ?? (ref != null ? 'ref #$ref' : 'element');

    final ctrl = _ensureController();
    if (ctrl == null) {
      notifier.recordAction(BrowserActionKind.click, targetDesc);
      return BrowserSnapshot(
        url: _ref.read(browserControllerProvider).currentUrl,
        title: 'WebView unavailable',
      );
    }

    // Look before acting: this both highlights the target in the live view and
    // yields the descriptor that risk classification needs. `browser_click`
    // defaults to allow, so without this a "Pay now" button needed no
    // approval while permissions.json claimed payments were denied.
    final gate = await _gateClick(
      ctrl,
      ref: ref,
      selector: selector,
      text: text,
      targetDesc: targetDesc,
    );
    if (!gate.allowed) {
      notifier.recordAction(
        BrowserActionKind.click,
        targetDesc,
        status: 'denied',
      );
      throw StateError(gate.reason);
    }
    notifier.recordAction(BrowserActionKind.click, targetDesc);

    _loadCompleter = Completer<void>();
    final raw = await ctrl.runJavaScriptReturningResult(
      BrowserScripts.clickElementJs(ref: ref, selector: selector, text: text),
    );
    final decoded =
        jsonDecode(_decodeJsString(raw)) as Map<String, dynamic>? ?? const {};
    if (decoded['ok'] != true) {
      throw StateError((decoded['error'] as String?) ?? 'Click failed');
    }

    final href = (decoded['href'] as String?) ?? '';
    final beforeUrl = _ref.read(browserControllerProvider).currentUrl;
    await _waitForLoad(timeoutSec: 6);
    final afterUrl = _ref.read(browserControllerProvider).currentUrl;

    // If a link click didn't trigger navigation, navigate directly to its href.
    if (afterUrl == beforeUrl && href.startsWith('http')) {
      _loadCompleter = Completer<void>();
      await ctrl.loadRequest(Uri.parse(href));
      await _waitForLoad(timeoutSec: 10);
    }
    return snapshot();
  }

  @override
  Future<BrowserSnapshot> type({
    int? ref,
    String? selector,
    required String text,
    bool submit = false,
  }) async {
    _assertAgentMayDrive('Typing');
    final notifier = _ref.read(browserControllerProvider.notifier);
    final targetDesc = selector ?? (ref != null ? 'ref #$ref' : 'search box');
    notifier.recordAction(BrowserActionKind.type, targetDesc, value: text);

    final ctrl = _ensureController();
    if (ctrl == null) {
      return BrowserSnapshot(
        url: _ref.read(browserControllerProvider).currentUrl,
        title: 'WebView unavailable',
      );
    }

    // Highlight the field before filling it, so the live view shows where the
    // text is going. A submit also needs the credential gate, which the
    // descriptor from this same call feeds.
    final gate = await _gateType(
      ctrl,
      ref: ref,
      selector: selector,
      submit: submit,
    );
    if (!gate.allowed) {
      notifier.recordAction(
        BrowserActionKind.type,
        targetDesc,
        status: 'denied',
      );
      throw StateError(gate.reason);
    }

    if (submit) _loadCompleter = Completer<void>();
    final raw = await ctrl.runJavaScriptReturningResult(
      BrowserScripts.typeElementJs(
        ref: ref,
        selector: selector,
        text: text,
        submit: submit,
      ),
    );
    final decoded =
        jsonDecode(_decodeJsString(raw)) as Map<String, dynamic>? ?? const {};
    if (decoded['ok'] != true) {
      throw StateError((decoded['error'] as String?) ?? 'Type failed');
    }
    if (submit) {
      notifier.recordAction(BrowserActionKind.submit, targetDesc, value: text);
      await _waitForLoad(timeoutSec: 10);
    } else {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return snapshot();
  }

  @override
  Future<BrowserSnapshot> pressKey(String key) async {
    _assertAgentMayDrive('Pressing a key');
    final notifier = _ref.read(browserControllerProvider.notifier);

    final ctrl = _ensureController();
    if (ctrl == null) return snapshot();

    final gate = await _gatePressKey(ctrl, key);
    if (!gate.allowed) {
      notifier.recordAction(
        BrowserActionKind.click,
        'key:$key',
        status: 'denied',
      );
      throw StateError(gate.reason);
    }
    notifier.recordAction(BrowserActionKind.click, 'key:$key');
    if (key.toLowerCase() == 'enter') {
      _loadCompleter = Completer<void>();
    }
    await ctrl.runJavaScriptReturningResult(BrowserScripts.pressKeyJs(key));
    if (key.toLowerCase() == 'enter') {
      await _waitForLoad(timeoutSec: 10);
    } else {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return snapshot();
  }

  @override
  Future<BrowserSnapshot> scroll({
    String direction = 'down',
    int pixels = 600,
  }) async {
    _assertAgentMayDrive('Scrolling');
    final ctrl = _ensureController();
    if (ctrl == null) return snapshot();
    await ctrl.runJavaScriptReturningResult(
      BrowserScripts.scrollJs(direction: direction, pixels: pixels),
    );
    await Future<void>.delayed(const Duration(milliseconds: 400));
    return snapshot();
  }

  @override
  Future<String> extract({String? query}) async {
    final notifier = _ref.read(browserControllerProvider.notifier);
    notifier.recordAction(BrowserActionKind.extract, query ?? 'page');
    final ctrl = _ensureController();
    if (ctrl == null) return 'WebView unavailable on this platform.';
    final raw = await ctrl.runJavaScriptReturningResult(
      BrowserScripts.extractContentJs(query: query),
    );
    final jsonStr = _decodeJsString(raw);
    try {
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      final buf = StringBuffer()
        ..writeln('URL: ${decoded['url']}')
        ..writeln('Title: ${decoded['title']}');
      final items = (decoded['items'] as List<dynamic>?) ?? const [];
      if (items.isNotEmpty) {
        buf.writeln('Extracted items:');
        for (final it in items.take(12)) {
          if (it is! Map) continue;
          buf.writeln('- ${it['title']} (${it['url']})');
          final snip = (it['snippet'] ?? '').toString();
          if (snip.isNotEmpty && snip != it['title']) {
            buf.writeln('  $snip');
          }
        }
      } else {
        buf.writeln('Text: ${decoded['text']}');
      }
      return buf.toString().trim();
    } catch (_) {
      return jsonStr;
    }
  }
  /// Classifies what pressing [key] would commit, and gates it like a click.
  ///
  /// Enter submits the focused form, so `browser_press_key` could carry out a
  /// payment or a login that `browser_click` would have stopped. Only keys
  /// that submit are gated; ordinary typing keys pass straight through.
  Future<({bool allowed, String reason})> _gatePressKey(
    WebViewController ctrl,
    String key,
  ) async {
    final k = key.toLowerCase();
    if (k != 'enter' && k != 'return' && k != 'numpadenter') {
      return (allowed: true, reason: '');
    }

    ElementDescriptor element;
    bool inForm;
    try {
      final raw = await ctrl.runJavaScriptReturningResult(
        BrowserFocusScripts.inspectFocusedJs(),
      );
      final decoded =
          jsonDecode(_decodeJsString(raw)) as Map<String, dynamic>? ??
          const <String, dynamic>{};
      if (decoded['ok'] != true) return (allowed: true, reason: '');
      inForm = decoded['inForm'] == true;
      element = ElementDescriptor.fromJson(
        (decoded['element'] as Map?)?.cast<String, dynamic>() ?? const {},
      );
    } catch (_) {
      // Unreadable page: fall through rather than block ordinary browsing.
      return (allowed: true, reason: '');
    }

    // Enter outside a form does not submit anything.
    if (!inForm) return (allowed: true, reason: '');

    const classifier = BrowserRiskClassifier();
    final risk = element.hasPasswordField
        ? BrowserRisk.auth
        : classifier.classify(element);
    final permKey = risk == BrowserRisk.safe
        ? 'browser_submit'
        : risk.permissionKey;
    final summary = risk == BrowserRisk.safe
        ? 'Submit the focused form with Enter'
        : '${classifier.describe(element, risk)} (via Enter)';

    final decision = _evaluateBrowserRiskKey(permKey);
    if (decision == ToolPermissionDecision.allow) {
      return (allowed: true, reason: '');
    }
    if (decision == ToolPermissionDecision.deny) {
      return (
        allowed: false,
        reason: 'Blocked by permissions.json ($permKey: deny). $summary.',
      );
    }

    final approved = await _ref
        .read(browserControllerProvider.notifier)
        .requestApproval(
          kind: risk == BrowserRisk.auth
              ? BrowserActionKind.login
              : BrowserActionKind.submit,
          url: _ref.read(browserControllerProvider).currentUrl,
          summary: summary,
        );
    return approved
        ? (allowed: true, reason: '')
        : (allowed: false, reason: 'User denied: $summary ($permKey).');
  }
}

final browserEngineProvider = Provider<BrowserEngine>((ref) {
  final engine = BrowserEngine(ref);
  ref.onDispose(engine.dispose);
  return engine;
});
