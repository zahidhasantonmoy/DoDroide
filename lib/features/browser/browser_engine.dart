import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'browser_controller.dart';
import 'browser_models.dart';
import 'browser_scripts.dart';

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
      return BrowserSnapshot(
        url: (decoded['url'] as String?) ?? currentUrl,
        title: (decoded['title'] as String?) ?? '',
        blocker: decoded['blocker'] as String?,
        elements: rawEls
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
        visibleText: (decoded['visibleText'] as String?) ?? '',
      );
    } catch (e) {
      return BrowserSnapshot(
        url: currentUrl,
        title: '',
        visibleText: 'Snapshot error: $e',
      );
    }
  }

  @override
  Future<BrowserSnapshot> click({
    int? ref,
    String? selector,
    String? text,
  }) async {
    final notifier = _ref.read(browserControllerProvider.notifier);
    final targetDesc =
        text ?? selector ?? (ref != null ? 'ref #$ref' : 'element');
    notifier.recordAction(BrowserActionKind.click, targetDesc);

    final ctrl = _ensureController();
    if (ctrl == null) {
      return BrowserSnapshot(
        url: _ref.read(browserControllerProvider).currentUrl,
        title: 'WebView unavailable',
      );
    }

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
    final notifier = _ref.read(browserControllerProvider.notifier);
    notifier.recordAction(BrowserActionKind.click, 'key:$key');

    final ctrl = _ensureController();
    if (ctrl == null) return snapshot();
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
}

final browserEngineProvider = Provider<BrowserEngine>((ref) {
  final engine = BrowserEngine(ref);
  ref.onDispose(engine.dispose);
  return engine;
});
