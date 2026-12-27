import 'dart:convert';

/// Lightweight zero-dependency JS snippets injected into the embedded Chromium WebView
/// for API interception, Low-RAM Light Mode, and real interactive browser automation.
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

  /// Token-efficient DOM Accessibility Tree distiller (visible interactive elements only).
  /// Assigns `data-dd-ref` attributes for reliable follow-up click/type actions and detects
  /// CAPTCHA, login/OTP, or payment gates so the agent can pause and hand off to the user.
  static const String domDistillerJs = r'''
(function() {
  const url = String(location.href || '');
  const title = String(document.title || '').slice(0, 120);
  const bodyText = ((document.body && document.body.innerText) || '').replace(/\s+/g, ' ').trim();
  const lower = (url + ' ' + title + ' ' + bodyText.slice(0, 1200)).toLowerCase();

  let blocker = null;
  if (document.querySelector('iframe[src*="recaptcha"], iframe[src*="hcaptcha"], iframe[src*="turnstile"], .cf-turnstile, #captcha-form') ||
      lower.includes('verify you are human') || lower.includes('unusual traffic from your computer')) {
    blocker = 'captcha';
  } else if (document.querySelector('input[type="password"]')) {
    blocker = 'login';
  } else if (lower.includes('enter otp') || lower.includes('one-time password')) {
    blocker = 'otp';
  } else if (lower.includes('card number') && lower.includes('cvv')) {
    blocker = 'payment';
  }

  function isVisible(el) {
    if (!el || el.disabled) return false;
    const style = window.getComputedStyle(el);
    if (!style || style.display === 'none' || style.visibility === 'hidden' || Number(style.opacity) === 0) return false;
    const rect = el.getBoundingClientRect();
    return rect.width > 4 && rect.height > 4 && rect.bottom > -200 && rect.top < (window.innerHeight + 600);
  }

  const selector = 'input, textarea, select, button, a[href], [role="button"], [role="link"], [role="searchbox"], [role="combobox"]';
  const raw = Array.from(document.querySelectorAll(selector));
  const elements = [];
  let ref = 0;

  for (const el of raw) {
    if (ref >= 45) break;
    if (!isVisible(el)) continue;
    const tag = el.tagName.toLowerCase();
    const type = (el.getAttribute('type') || '').toLowerCase();
    if (type === 'hidden') continue;
    const isPw = type === 'password';
    const label = (
      el.getAttribute('aria-label') ||
      el.getAttribute('placeholder') ||
      el.getAttribute('title') ||
      (el.innerText || '').replace(/\s+/g, ' ').trim() ||
      el.getAttribute('name') ||
      el.getAttribute('id') ||
      ''
    ).slice(0, 80);
    const href = tag === 'a' ? (el.getAttribute('href') || '').slice(0, 140) : '';
    if (!label && !href && tag === 'a') continue;

    ref++;
    el.setAttribute('data-dd-ref', String(ref));
    elements.push({
      ref: ref,
      tag: tag,
      type: type || undefined,
      role: el.getAttribute('role') || undefined,
      label: label,
      href: href || undefined,
      value: isPw ? '••••••' : (el.value ? String(el.value).slice(0, 60) : undefined),
      isPassword: isPw || undefined
    });
  }

  return JSON.stringify({
    url: url,
    title: title,
    blocker: blocker,
    elements: elements,
    visibleText: bodyText.slice(0, 900)
  });
})();
''';

  static String clickElementJs({int? ref, String? selector, String? text}) {
    final payload = jsonEncode({
      'ref': ref,
      'selector': selector,
      'text': text,
    });
    return '''
(function() {
  const args = $payload;
  let el = null;
  if (args.ref) {
    el = document.querySelector('[data-dd-ref="' + String(args.ref) + '"]');
  }
  if (!el && args.selector) {
    try { el = document.querySelector(args.selector); } catch (_) {}
  }
  if (!el && args.text) {
    const target = String(args.text).toLowerCase();
    const candidates = Array.from(document.querySelectorAll('a, button, [role="button"], [role="link"], h3'));
    el = candidates.find(c => ((c.innerText || c.getAttribute('aria-label') || '').toLowerCase().includes(target)));
    if (el && el.tagName.toLowerCase() === 'h3' && el.closest('a')) {
      el = el.closest('a');
    }
  }
  if (!el) return JSON.stringify({ ok: false, error: 'Element not found' });
  try { el.scrollIntoView({ behavior: 'instant', block: 'center' }); } catch (_) {}
  const href = (el.tagName && el.tagName.toLowerCase() === 'a') ? el.href : (el.closest && el.closest('a') ? el.closest('a').href : '');
  const label = (el.getAttribute('aria-label') || el.innerText || '').replace(/\\s+/g, ' ').trim().slice(0, 80);
  try {
    el.dispatchEvent(new MouseEvent('pointerdown', { bubbles: true, cancelable: true }));
    el.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true }));
    el.dispatchEvent(new MouseEvent('mouseup', { bubbles: true, cancelable: true }));
    el.click();
  } catch (_) {
    try { el.click(); } catch (e) { return JSON.stringify({ ok: false, error: String(e) }); }
  }
  return JSON.stringify({ ok: true, label: label, href: href || '' });
})();
''';
  }

  static String typeElementJs({
    int? ref,
    String? selector,
    required String text,
    bool submit = false,
  }) {
    final payload = jsonEncode({
      'ref': ref,
      'selector': selector,
      'text': text,
      'submit': submit,
    });
    return '''
(function() {
  const args = $payload;
  let el = null;
  if (args.ref) {
    el = document.querySelector('[data-dd-ref="' + String(args.ref) + '"]');
  }
  if (!el && args.selector) {
    try { el = document.querySelector(args.selector); } catch (_) {}
  }
  if (!el) {
    el = document.querySelector('input[type="search"], textarea[name="q"], input[name="q"], input[type="text"], textarea');
  }
  if (!el) return JSON.stringify({ ok: false, error: 'Input element not found' });
  try { el.scrollIntoView({ behavior: 'instant', block: 'center' }); } catch (_) {}
  try { el.focus(); } catch (_) {}

  const proto = el.tagName.toLowerCase() === 'textarea'
    ? window.HTMLTextAreaElement.prototype
    : window.HTMLInputElement.prototype;
  const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
  if (setter) {
    setter.call(el, args.text);
  } else {
    el.value = args.text;
  }
  el.dispatchEvent(new Event('input', { bubbles: true }));
  el.dispatchEvent(new Event('change', { bubbles: true }));

  let submitted = false;
  if (args.submit) {
    const enterOpts = { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true };
    el.dispatchEvent(new KeyboardEvent('keydown', enterOpts));
    el.dispatchEvent(new KeyboardEvent('keypress', enterOpts));
    el.dispatchEvent(new KeyboardEvent('keyup', enterOpts));
    const form = el.closest('form');
    if (form) {
      if (typeof form.requestSubmit === 'function') {
        try { form.requestSubmit(); submitted = true; } catch (_) {}
      }
      if (!submitted) {
        try { form.submit(); submitted = true; } catch (_) {}
      }
    }
    if (!submitted) {
      const btn = document.querySelector('button[type="submit"], input[type="submit"], button[aria-label*="Search" i]');
      if (btn) { btn.click(); submitted = true; }
    }
  }
  return JSON.stringify({ ok: true, value: String(el.value || '').slice(0, 80), submitted: submitted });
})();
''';
  }

  static String pressKeyJs(String key) {
    final payload = jsonEncode({'key': key});
    return '''
(function() {
  const args = $payload;
  const k = args.key || 'Enter';
  const code = k === 'Enter' ? 13 : (k === 'Escape' ? 27 : (k === 'Tab' ? 9 : 0));
  const target = document.activeElement || document.body;
  const opts = { key: k, code: k, keyCode: code, which: code, bubbles: true, cancelable: true };
  target.dispatchEvent(new KeyboardEvent('keydown', opts));
  target.dispatchEvent(new KeyboardEvent('keypress', opts));
  target.dispatchEvent(new KeyboardEvent('keyup', opts));
  let submitted = false;
  if (k === 'Enter' && target && target.closest) {
    const form = target.closest('form');
    if (form) {
      try { form.submit(); submitted = true; } catch (_) {}
    }
  }
  return JSON.stringify({ ok: true, key: k, submitted: submitted });
})();
''';
  }

  static String scrollJs({String direction = 'down', int pixels = 600}) {
    final dy = direction.toLowerCase() == 'up' ? -pixels.abs() : pixels.abs();
    return '''
(function() {
  window.scrollBy(0, $dy);
  return JSON.stringify({ ok: true, scrollY: Math.round(window.scrollY || 0), dy: $dy });
})();
''';
  }

  static String extractContentJs({String? query}) {
    final q = jsonEncode((query ?? '').toLowerCase());
    return '''
(function() {
  const filter = $q;
  const items = [];
  const seen = new Set();

  // Extract structured result/product cards first (e.g., Google results, Daraz products).
  const cards = Array.from(document.querySelectorAll('a[href]')).slice(0, 120);
  for (const a of cards) {
    if (items.length >= 15) break;
    const text = (a.innerText || '').replace(/\\s+/g, ' ').trim();
    const href = a.href || '';
    if (text.length < 6 || text.length > 220) continue;
    if (!href.startsWith('http')) continue;
    const parentText = ((a.parentElement && a.parentElement.innerText) || '').replace(/\\s+/g, ' ').trim().slice(0, 220);
    const merged = text + (parentText && parentText !== text ? ' | ' + parentText : '');
    if (filter && !merged.toLowerCase().includes(filter)) continue;
    if (seen.has(href)) continue;
    seen.add(href);
    items.push({ title: text.slice(0, 120), url: href.slice(0, 160), snippet: parentText.slice(0, 140) });
  }

  const body = ((document.body && document.body.innerText) || '').replace(/\\s+/g, ' ').trim().slice(0, 1500);
  return JSON.stringify({
    url: String(location.href || ''),
    title: String(document.title || ''),
    items: items,
    text: body
  });
})();
''';
  }

  /// Finds an element, scrolls it into view, draws a labelled highlight over
  /// it, and reports what it is — without activating it.
  ///
  /// Two jobs in one round trip: the descriptor feeds risk classification
  /// before anything is clicked, and the highlight is what makes the agent's
  /// work visible live in the WebView.
  static String inspectAndHighlightJs({
    int? ref,
    String? selector,
    String? text,
    String badge = 'Agent',
    int holdMs = 1200,
  }) {
    final payload = jsonEncode({
      'ref': ref,
      'selector': selector,
      'text': text,
      'badge': badge,
      'holdMs': holdMs,
    });
    return '''
(function() {
  const args = $payload;
  let el = null;
  if (args.ref) {
    el = document.querySelector('[data-dd-ref="' + String(args.ref) + '"]');
  }
  if (!el && args.selector) {
    try { el = document.querySelector(args.selector); } catch (_) {}
  }
  if (!el && args.text) {
    const target = String(args.text).toLowerCase();
    const candidates = Array.from(document.querySelectorAll('a, button, [role="button"], [role="link"], input, h3'));
    el = candidates.find(c => ((c.innerText || c.value || c.getAttribute('aria-label') || '').toLowerCase().includes(target)));
    if (el && el.tagName.toLowerCase() === 'h3' && el.closest('a')) {
      el = el.closest('a');
    }
  }
  if (!el) return JSON.stringify({ ok: false, error: 'Element not found' });
  try { el.scrollIntoView({ behavior: 'instant', block: 'center' }); } catch (_) {}

  const form = el.closest ? el.closest('form') : null;
  const descriptor = {
    label: String(el.getAttribute('aria-label') || el.innerText || el.value || '').replace(/\\s+/g, ' ').trim().slice(0, 120),
    tag: String(el.tagName || '').toLowerCase(),
    type: String(el.getAttribute('type') || '').toLowerCase(),
    name: String(el.getAttribute('name') || ''),
    id: String(el.id || ''),
    href: String((el.tagName && el.tagName.toLowerCase() === 'a') ? (el.href || '') : ''),
    formAction: String(form ? (form.getAttribute('action') || '') : ''),
    inForm: !!form,
    hasPasswordField: !!(form && form.querySelector('input[type="password"]'))
  };

  // Highlight overlay. Positioned in page coordinates and removed on a timer,
  // so it cannot survive into a screenshot of the next action.
  try {
    const old = document.getElementById('__dodroide_hl__');
    if (old) old.remove();
    const r = el.getBoundingClientRect();
    const box = document.createElement('div');
    box.id = '__dodroide_hl__';
    box.setAttribute('data-dodroide-overlay', '1');
    box.style.cssText = [
      'position:fixed',
      'left:' + Math.max(0, r.left - 3) + 'px',
      'top:' + Math.max(0, r.top - 3) + 'px',
      'width:' + Math.max(8, r.width + 6) + 'px',
      'height:' + Math.max(8, r.height + 6) + 'px',
      'border:2px solid #7C5CFF',
      'border-radius:6px',
      'box-shadow:0 0 0 9999px rgba(12,10,24,0.28), 0 0 14px rgba(124,92,255,0.9)',
      'pointer-events:none',
      'z-index:2147483647',
      'transition:opacity 220ms ease'
    ].join(';');
    const tag = document.createElement('div');
    tag.textContent = String(args.badge || 'Agent');
    tag.style.cssText = [
      'position:absolute',
      'left:0',
      'top:-22px',
      'padding:1px 7px',
      'font:600 11px/16px -apple-system,Roboto,sans-serif',
      'color:#fff',
      'background:#7C5CFF',
      'border-radius:4px',
      'white-space:nowrap'
    ].join(';');
    box.appendChild(tag);
    document.documentElement.appendChild(box);
    const hold = Number(args.holdMs) || 1200;
    setTimeout(function() {
      const n = document.getElementById('__dodroide_hl__');
      if (n) { n.style.opacity = '0'; setTimeout(function() { if (n) n.remove(); }, 240); }
    }, hold);
  } catch (_) {}

  return JSON.stringify({ ok: true, element: descriptor });
})();
''';
  }

  /// Removes any highlight the agent left behind, e.g. when it stops.
  static String clearHighlightJs() => '''
(function() {
  const n = document.getElementById('__dodroide_hl__');
  if (n) n.remove();
  return JSON.stringify({ ok: true });
})();
''';
}

extension BrowserFocusScripts on BrowserScripts {
  /// Describes what pressing Enter would actually submit.
  ///
  /// Enter on a focused field submits its form, which is the same consequential
  /// act as clicking the form's submit button — so it needs the same risk
  /// classification. The descriptor mirrors [BrowserScripts.inspectAndHighlightJs]
  /// so one [ElementDescriptor] parser serves both, but it describes the
  /// *submit target* (the form's button where there is one), not the field the
  /// caret happens to sit in.
  static String inspectFocusedJs() => '''
(function() {
  const active = document.activeElement;
  if (!active || active === document.body) {
    return JSON.stringify({ ok: false, error: 'Nothing focused' });
  }
  const form = active.closest ? active.closest('form') : null;
  // Prefer the form's own submit control: its label is what tells a payment
  // apart from a search, and that is what the user would have clicked.
  let el = active;
  if (form) {
    const submit = form.querySelector(
      'button[type="submit"], input[type="submit"], button:not([type])'
    );
    if (submit) el = submit;
  }
  const descriptor = {
    label: String(el.getAttribute('aria-label') || el.innerText || el.value || '').replace(/\\s+/g, ' ').trim().slice(0, 120),
    tag: String(el.tagName || '').toLowerCase(),
    type: String(el.getAttribute('type') || '').toLowerCase(),
    name: String(el.getAttribute('name') || ''),
    id: String(el.id || ''),
    href: '',
    formAction: String(form ? (form.getAttribute('action') || '') : ''),
    inForm: !!form,
    hasPasswordField: !!(form && form.querySelector('input[type="password"]'))
  };
  return JSON.stringify({ ok: true, element: descriptor, inForm: !!form });
})();
''';
}

/// JS helpers for PC Mode Browser Agent live view masking & remote Take over (§7).
class PcModeBrowserScripts {
  const PcModeBrowserScripts._();

  /// Masks password fields directly inside the phone WebView before screenshots
  /// are encoded and streamed to any browser viewer.
  static String maskPasswordFieldsJs() => '''
(function() {
  const pw = Array.from(document.querySelectorAll('input[type="password"]'));
  for (const el of pw) {
    el.setAttribute('data-dd-masked', '1');
    el.style.webkitTextSecurity = 'disc';
    el.style.color = 'transparent';
    el.style.textShadow = '0 0 8px rgba(0,0,0,0.8)';
    el.style.backgroundColor = '#111827';
  }
  return JSON.stringify({ ok: true, hasPasswordField: pw.length > 0, count: pw.length });
})();
''';

  /// Clicks normalized coordinates `[0..1, 0..1]` during remote Take over.
  static String clickAtPointJs(double normX, double normY) => '''
(function() {
  const x = Math.round(window.innerWidth * ${normX.clamp(0.0, 1.0)});
  const y = Math.round(window.innerHeight * ${normY.clamp(0.0, 1.0)});
  const el = document.elementFromPoint(x, y);
  if (!el) return JSON.stringify({ ok: false, error: 'No element at point' });
  try { el.focus(); } catch (_) {}
  try { el.click(); } catch (_) {}
  return JSON.stringify({ ok: true, tag: String(el.tagName || '').toLowerCase(), x, y });
})();
''';

  /// Types text into the currently focused element during remote Take over.
  static String typeAtPointJs(String text, {bool submit = false}) {
    final payload = jsonEncode({'text': text, 'submit': submit});
    return '''
(function() {
  const args = $payload;
  const el = document.activeElement;
  if (!el || el === document.body) {
    return JSON.stringify({ ok: false, error: 'No focused element' });
  }
  el.value = args.text;
  el.dispatchEvent(new Event('input', { bubbles: true }));
  el.dispatchEvent(new Event('change', { bubbles: true }));
  if (args.submit && el.form) {
    try { el.form.requestSubmit(); } catch (_) { try { el.form.submit(); } catch (_) {} }
  }
  return JSON.stringify({ ok: true });
})();
''';
  }
}
