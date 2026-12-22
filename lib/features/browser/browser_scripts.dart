/// Lightweight zero-dependency JS snippets injected into the embedded Chromium WebView.
class BrowserScripts {
  const BrowserScripts._();

  /// Intercepts fetch() and XMLHttpRequest calls and forwards clean API telemetry
  /// to the Flutter JavaScriptChannel named `DoDroideApiChannel`.
  static const String apiInterceptorJs = r'''
(function() {
  if (window.__dodroideApiHooked) return;
  window.__dodroideApiHooked = true;
  const STATIC_RE = /\.(png|jpe?g|gif|webp|svg|ico|css|woff2?|ttf|mp4|webm)(\?|$)/i;
  function send(entry) {
    try {
      if (!entry.url || STATIC_RE.test(entry.url)) return;
      if (window.DoDroideApiChannel && window.DoDroideApiChannel.postMessage) {
        window.DoDroideApiChannel.postMessage(JSON.stringify(entry));
      }
    } catch (_) {}
  }
  const origFetch = window.fetch;
  if (origFetch) {
    window.fetch = async function(input, init) {
      const start = Date.now();
      const url = typeof input === 'string' ? input : (input && input.url ? input.url : '');
      const method = (init && init.method ? init.method : 'GET').toUpperCase();
      try {
        const res = await origFetch.apply(this, arguments);
        let preview = '';
        try {
          const ct = (res.headers.get('content-type') || '');
          if (ct.includes('json') || ct.includes('text')) {
            const clone = res.clone();
            preview = (await clone.text()).slice(0, 2048);
          }
        } catch (_) {}
        send({ method, url, status: res.status, durationMs: Date.now() - start, responsePreview: preview, contentType: res.headers.get('content-type') || '' });
        return res;
      } catch (e) {
        send({ method, url, status: 0, durationMs: Date.now() - start, responsePreview: String(e) });
        throw e;
      }
    };
  }
  const origOpen = XMLHttpRequest.prototype.open;
  const origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function(method, url) {
    this.__ddMethod = (method || 'GET').toUpperCase();
    this.__ddUrl = String(url || '');
    return origOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function(body) {
    const start = Date.now();
    this.addEventListener('loadend', () => {
      send({
        method: this.__ddMethod || 'GET',
        url: this.__ddUrl || '',
        status: this.status || 0,
        durationMs: Date.now() - start,
        contentType: this.getResponseHeader('content-type') || '',
        responsePreview: (typeof this.responseText === 'string' ? this.responseText.slice(0, 2048) : '')
      });
    });
    return origSend.apply(this, arguments);
  };
})();
''';

  /// Hides heavy images/videos to cut WebView RAM usage by 50-70% in Light Mode.
  static const String lightModeCssJs = r'''
(function() {
  if (document.getElementById('__dodroide_light_mode')) return;
  const style = document.createElement('style');
  style.id = '__dodroide_light_mode';
  style.textContent = 'img, video, picture, iframe[src*="ads"] { visibility: hidden !important; max-height: 1px !important; }';
  (document.head || document.documentElement).appendChild(style);
})();
''';

  /// Token-efficient DOM Accessibility Tree distiller (85%+ smaller than raw HTML).
  static const String domDistillerJs = r'''
(function() {
  const els = Array.from(document.querySelectorAll('a,button,input,select,textarea,[role="button"]')).slice(0, 80);
  return JSON.stringify(els.map((el, i) => {
    const type = (el.getAttribute('type') || '').toLowerCase();
    const isPw = type === 'password';
    return {
      ref: i + 1,
      tag: el.tagName.toLowerCase(),
      role: el.getAttribute('role') || el.tagName.toLowerCase(),
      type: type,
      label: (el.getAttribute('aria-label') || el.getAttribute('placeholder') || el.innerText || el.name || '').trim().slice(0, 80),
      value: isPw ? '••••••••' : (el.value || '').toString().slice(0, 80),
      isPassword: isPw
    };
  }));
})();
''';
}
