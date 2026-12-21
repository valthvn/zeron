-- DOM helper injected into the real browser panel's page by the browser agent.
-- It stays synchronous: WebKitGTK's web:eval does not await JavaScript Promises.

return [==[
(() => {
  const VERSION = '2';
  const existing = window.__zeronBrowserAgent;
  if (existing && existing.version === VERSION) return VERSION;

  const refs = new Map();
  let seq = 0;
  let generation = 0;
  const MAX_TEXT = 20000;
  const DIAG_MAX = 100;
  const CURSOR_IDLE_MS = 700;
  const CURSOR_HUMAN_MS = 1800;
  const SECRET = /password|passwd|passcode|secret|token|api[-_]?key|csrf|nonce|signature|credential|one[-_]?time|(?:^|[^a-z])otp(?:[^a-z]|$)|cc[-_]?(?:num|number|cvc|cvv)/i;
  const SECRET_PARAM = /pass|secret|token|key|auth|session|csrf|sig|code|state|credential|jwt|ticket/i;
  const OPAQUE = /^(?:eyJ[\w-]+\.[\w-]+\.[\w-]*|[A-Za-z0-9+/_=-]{40,})$/;
  const SKIP = new Set(['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'META', 'LINK', 'HEAD', 'TITLE', 'BASE']);
  const INTERACTIVE_TAGS = new Set(['A', 'BUTTON', 'INPUT', 'SELECT', 'TEXTAREA', 'SUMMARY']);
  const STRUCTURAL_TAGS = new Set([
    'H1', 'H2', 'H3', 'H4', 'H5', 'H6', 'MAIN', 'NAV', 'HEADER', 'FOOTER', 'FORM',
    'TABLE', 'DIALOG', 'DETAILS', 'LABEL', 'IFRAME',
  ]);
  const INTERACTIVE_ROLES = new Set([
    'link', 'button', 'checkbox', 'radio', 'switch', 'tab', 'menuitem', 'menuitemcheckbox',
    'menuitemradio', 'option', 'combobox', 'textbox', 'searchbox', 'spinbutton', 'slider',
    'listbox', 'treeitem',
  ]);
  const STRUCTURAL_ROLES = new Set([
    'main', 'navigation', 'banner', 'contentinfo', 'form', 'dialog', 'alertdialog', 'region',
    'table', 'heading', 'tabpanel', 'alert', 'status',
  ]);

  const clip = (value, n) => {
    const text = String(value == null ? '' : value);
    return text.length > n ? text.slice(0, Math.max(0, n - 1)) + '…' : text;
  };
  const squash = (value) => String(value == null ? '' : value).replace(/\s+/g, ' ').trim();
  const isoNow = (ms) => new Date(ms == null ? Date.now() : ms).toISOString();
  const parseColor = (value, fallback) => {
    const text = String(value == null ? '' : value).trim();
    let match = /^#([0-9a-f]{3}|[0-9a-f]{6})$/i.exec(text);
    if (match) {
      let hex = match[1];
      if (hex.length === 3) hex = hex.split('').map((c) => c + c).join('');
      return [parseInt(hex.slice(0, 2), 16), parseInt(hex.slice(2, 4), 16), parseInt(hex.slice(4, 6), 16)];
    }
    match = /^rgba?\(\s*([\d.]+)[,\s]+([\d.]+)[,\s]+([\d.]+)/i.exec(text);
    if (match) {
      return [Number(match[1]), Number(match[2]), Number(match[3])].map((n) => Math.max(0, Math.min(255, n)));
    }
    return fallback;
  };
  const colorWithAlpha = (value, alpha) => {
    const [r, g, b] = parseColor(value, [37, 99, 235]);
    return `rgba(${Math.round(r)},${Math.round(g)},${Math.round(b)},${alpha})`;
  };
  const viewOf = (el) => (el && el.ownerDocument && el.ownerDocument.defaultView) || window;
  const docOf = (el) => (el && el.ownerDocument) || document;
  const esc = (value) => {
    const css = window.CSS;
    return css && css.escape ? css.escape(String(value)) : String(value).replace(/[^\w-]/g, '\\$&');
  };
  const scrubParams = (params) => {
    let changed = false;
    for (const key of [...params.keys()]) {
      if (SECRET_PARAM.test(key) || OPAQUE.test(params.get(key) || '')) {
        params.set(key, 'redacted');
        changed = true;
      }
    }
    return changed;
  };
  const scrubUrl = (value) => {
    if (value == null) return null;
    let url;
    try {
      url = new URL(String(value), location.href);
    } catch {
      return clip(value, 300);
    }
    if (!/^(https?|wss?):$/.test(url.protocol)) return clip(value, 300);
    url.username = '';
    url.password = '';
    scrubParams(url.searchParams);
    if (url.hash.includes('=')) {
      const params = new URLSearchParams(url.hash.slice(1));
      if (scrubParams(params)) url.hash = params.toString();
    }
    return clip(url.href, 500);
  };

  const consoleEntries = [];
  const networkEntries = [];
  const pushBounded = (list, entry) => {
    list.push(entry);
    if (list.length > DIAG_MAX) list.splice(0, list.length - DIAG_MAX);
  };
  const diagText = (value) => {
    if (typeof value === 'string') return clip(value, 1000);
    if (value instanceof Error) return clip(value.stack || value.message || String(value), 1000);
    try {
      const json = JSON.stringify(value);
      return clip(json === undefined ? String(value) : json, 1000);
    } catch {
      return clip(String(value), 1000);
    }
  };
  const pushConsole = (level, text, source) => {
    const entry = { level: String(level), text: clip(squash(text), 1000), timestamp: isoNow() };
    if (source) entry.source = clip(source, 300);
    pushBounded(consoleEntries, entry);
  };
  const pushNetwork = (entry) => {
    const record = {
      url: scrubUrl(entry.url) || '',
      method: clip(String(entry.method || 'GET').toUpperCase(), 12),
      status: entry.status == null ? null : Number(entry.status),
      failed: entry.failed === true,
      error_text: entry.error_text ? clip(entry.error_text, 300) : null,
      timestamp: entry.timestamp || isoNow(),
    };
    pushBounded(networkEntries, record);
    return record;
  };
  const installDiagnostics = () => {
    if (window.__zeronAgentDiagnostics) return;
    try {
      Object.defineProperty(window, '__zeronAgentDiagnostics', { value: true, configurable: true });
    } catch {
      window.__zeronAgentDiagnostics = true;
    }
    for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
      const original = console[level];
      if (typeof original !== 'function') continue;
      console[level] = function(...args) {
        try {
          pushConsole(level, args.map(diagText).join(' '));
        } catch {}
        return original.apply(this, args);
      };
    }
    window.addEventListener('error', (event) => {
      const where = event.filename ? `${event.filename}:${event.lineno || 0}:${event.colno || 0}` : undefined;
      pushConsole('error', event.message || (event.error && (event.error.stack || event.error.message)) || 'Script error', where);
    });
    window.addEventListener('unhandledrejection', (event) => {
      pushConsole('error', `Unhandled rejection: ${diagText(event.reason)}`);
    });
    if (typeof window.fetch === 'function') {
      const originalFetch = window.fetch;
      window.fetch = function(input, init) {
        const url = typeof input === 'string' ? input : (input && input.url) || String(input);
        const method = (init && init.method) || (input && input.method) || 'GET';
        const record = pushNetwork({ url, method, status: null, failed: false, timestamp: isoNow() });
        return originalFetch.apply(this, arguments).then((response) => {
          record.status = response.status;
          return response;
        }, (error) => {
          record.failed = true;
          record.error_text = error && error.message || String(error);
          return Promise.reject(error);
        });
      };
    }
    const XHR = window.XMLHttpRequest;
    if (XHR && XHR.prototype) {
      const originalOpen = XHR.prototype.open;
      const originalSend = XHR.prototype.send;
      XHR.prototype.open = function(method, url) {
        this.__zeronNetwork = { url: String(url), method: String(method || 'GET'), status: null, failed: false, timestamp: isoNow() };
        return originalOpen.apply(this, arguments);
      };
      XHR.prototype.send = function() {
        const record = this.__zeronNetwork ? pushNetwork(this.__zeronNetwork) : null;
        if (record) this.__zeronNetwork = null;
        if (record) {
          this.addEventListener('loadend', () => {
            try {
              record.status = this.status || null;
              record.failed = this.status === 0;
            } catch {}
          });
        }
        return originalSend.apply(this, arguments);
      };
    }
  };
  const resourceEntries = () => {
    try {
      if (!window.performance || typeof performance.getEntriesByType !== 'function') return [];
      return performance.getEntriesByType('resource').slice(-60).map((entry) => ({
        url: scrubUrl(entry.name) || '',
        initiator_type: clip(entry.initiatorType || '', 40),
        duration_ms: Math.round(entry.duration || 0),
        transfer_size: entry.transferSize || 0,
        timestamp: isoNow((performance.timeOrigin || 0) + (entry.startTime || 0)),
      }));
    } catch {
      return [];
    }
  };
  const unique = (doc, sel) => {
    try {
      return doc.querySelectorAll(sel).length === 1;
    } catch {
      return false;
    }
  };
  const selectorOf = (el) => {
    try {
      if (el.getRootNode && el.getRootNode() !== document) return null;
    } catch {
      return null;
    }
    const doc = docOf(el);
    if (el.id && unique(doc, '#' + esc(el.id))) return '#' + esc(el.id);
    const parts = [];
    for (let node = el; node && node.nodeType === 1 && node !== doc.documentElement; node = node.parentElement) {
      if (node !== el && node.id && unique(doc, '#' + esc(node.id))) {
        parts.unshift('#' + esc(node.id));
        break;
      }
      let part = node.tagName.toLowerCase();
      const testid = node.getAttribute('data-testid');
      if (testid) {
        part += '[data-testid="' + testid.replace(/"/g, '\\"') + '"]';
      } else {
        const classes = [...node.classList].slice(0, 2);
        if (classes.length) part += classes.map((c) => '.' + esc(c)).join('');
        const parent = node.parentElement;
        if (parent && !testid) {
          const same = [...parent.children].filter((c) => c.tagName === node.tagName);
          if (same.length > 1) part += ':nth-of-type(' + (same.indexOf(node) + 1) + ')';
        }
      }
      parts.unshift(part);
      if (parts.length >= 6) break;
      if (unique(doc, parts.join(' > '))) break;
    }
    const out = parts.join(' > ');
    return out.length <= 240 ? out : null;
  };
  const roleOf = (el) => {
    const explicit = el.getAttribute('role');
    if (explicit) return explicit.trim().split(/\s+/)[0];
    const tag = el.tagName;
    if (tag === 'INPUT') {
      const type = (el.getAttribute('type') || 'text').toLowerCase();
      if (type === 'checkbox') return 'checkbox';
      if (type === 'radio') return 'radio';
      if (type === 'button' || type === 'submit' || type === 'reset' || type === 'file' || type === 'image') return 'button';
      if (type === 'range') return 'slider';
      if (type === 'number') return 'spinbutton';
      if (type === 'search') return 'searchbox';
      return 'textbox';
    }
    if (tag === 'A') return el.hasAttribute('href') ? 'link' : '';
    if (tag === 'BUTTON' || tag === 'SUMMARY') return 'button';
    if (tag === 'SELECT') return el.multiple ? 'listbox' : 'combobox';
    if (tag === 'TEXTAREA') return 'textbox';
    if (tag === 'IMG') return 'img';
    if (/^H[1-6]$/.test(tag)) return 'heading';
    if (tag === 'NAV') return 'navigation';
    if (tag === 'MAIN') return 'main';
    if (tag === 'HEADER') return 'banner';
    if (tag === 'FOOTER') return 'contentinfo';
    if (tag === 'ASIDE') return 'complementary';
    if (tag === 'SECTION') return (el.getAttribute('aria-label') || el.getAttribute('aria-labelledby')) ? 'region' : '';
    if (tag === 'FORM') return 'form';
    if (tag === 'TABLE') return 'table';
    if (tag === 'TR') return 'row';
    if (tag === 'TD') return 'cell';
    if (tag === 'TH') return 'columnheader';
    if (tag === 'UL' || tag === 'OL') return 'list';
    if (tag === 'LI') return 'listitem';
    if (tag === 'DIALOG') return 'dialog';
    if (tag === 'IFRAME') return 'frame';
    return '';
  };
  const accessibleName = (el, role) => {
    const aria = el.getAttribute('aria-label');
    if (aria) return clip(squash(aria), 160);
    const by = el.getAttribute('aria-labelledby');
    if (by) {
      const doc = docOf(el);
      const label = by.split(/\s+/).map((id) => {
        const found = doc.getElementById(id);
        return found ? found.innerText || found.textContent || '' : '';
      }).join(' ');
      if (squash(label)) return clip(squash(label), 160);
    }
    if (el.labels && el.labels.length) {
      const label = [...el.labels].map((l) => l.innerText || l.textContent || '').join(' ');
      if (squash(label)) return clip(squash(label), 160);
    }
    if (el.tagName === 'IMG') {
      const alt = el.getAttribute('alt');
      if (alt) return clip(squash(alt), 160);
    }
    if (el.tagName === 'INPUT' && /^(button|submit|reset)$/i.test(el.type || '')) {
      const value = el.getAttribute('value');
      if (value) return clip(squash(value), 160);
    }
    if (INTERACTIVE_ROLES.has(role) || STRUCTURAL_ROLES.has(role) || /^H[1-6]$/.test(el.tagName)) {
      const raw = String(el.innerText || el.textContent || '');
      const text = squash(raw.slice(0, 400));
      if (text) return clip(text, 160);
    }
    if (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA') {
      const placeholder = el.getAttribute('placeholder');
      if (placeholder) return clip(squash(placeholder), 160);
      const title = el.getAttribute('title');
      if (title) return clip(squash(title), 160);
    }
    if (el.tagName === 'IFRAME') {
      const title = el.getAttribute('title');
      if (title) return clip(squash(title), 160);
      return clip(scrubUrl(el.getAttribute('src')) || '', 160);
    }
    return '';
  };
  const secretField = (el) => {
    const tag = el.tagName;
    if (tag !== 'INPUT' && tag !== 'TEXTAREA' && !el.isContentEditable) return false;
    if (tag === 'INPUT') {
      const type = (el.getAttribute('type') || el.type || 'text').toLowerCase();
      if (type === 'password') return true;
    }
    const autocomplete = (el.getAttribute('autocomplete') || '').toLowerCase();
    if (/password|one-time-code/.test(autocomplete)) return true;
    const hay = [
      el.getAttribute('name') || '',
      el.id || '',
      el.getAttribute('aria-label') || '',
      el.getAttribute('placeholder') || '',
    ].join(' ');
    return SECRET.test(hay);
  };
  const fieldValue = (el) => {
    const tag = el.tagName;
    if (tag === 'INPUT') {
      const type = (el.getAttribute('type') || el.type || 'text').toLowerCase();
      if (type === 'hidden' || type === 'file' || type === 'password' || secretField(el)) return null;
      if (type === 'checkbox' || type === 'radio' || type === 'button' || type === 'submit' || type === 'reset' || type === 'image') return null;
      return clip(el.value, 200);
    }
    if (tag === 'TEXTAREA') return secretField(el) ? null : clip(el.value, 200);
    if (tag === 'SELECT') {
      if (el.multiple) {
        return [...el.selectedOptions].slice(0, 12).map((o) => clip(o.value, 120));
      }
      return clip(el.value, 120);
    }
    if (el.isContentEditable) return secretField(el) ? null : clip(squash(el.innerText || el.textContent || ''), 200);
    return null;
  };
  const checkedOf = (el) => {
    if ('checked' in el && typeof el.checked === 'boolean') return el.checked;
    const aria = el.getAttribute('aria-checked');
    if (aria === 'true') return true;
    if (aria === 'false') return false;
    return null;
  };
  const isVisible = (el) => {
    if (!el || !el.isConnected || el.hidden) return false;
    if (el.closest('[hidden], [inert], [aria-hidden="true"]')) return false;
    const view = viewOf(el);
    const style = view.getComputedStyle(el);
    if (!style || style.display === 'none' || style.visibility === 'hidden' || style.visibility === 'collapse') return false;
    if (parseFloat(style.opacity || '1') === 0) return false;
    const rect = el.getBoundingClientRect();
    return rect.width > 0 && rect.height > 0;
  };
  const rectOf = (el, offset) => {
    const rect = el.getBoundingClientRect();
    const ox = offset ? offset.x : 0;
    const oy = offset ? offset.y : 0;
    return {
      x: Math.round(rect.left + ox),
      y: Math.round(rect.top + oy),
      w: Math.round(rect.width),
      h: Math.round(rect.height),
    };
  };
  const frameOf = (el) => {
    try {
      const root = el.getRootNode();
      return root && root !== document && root.defaultView ? root.defaultView.frameElement : null;
    } catch {
      return null;
    }
  };
  const scrollIntoView = (el) => {
    try {
      const frame = frameOf(el);
      if (frame) frame.scrollIntoView({ block: 'center', inline: 'center' });
      el.scrollIntoView({ block: 'center', inline: 'center' });
    } catch {
      try {
        el.scrollIntoView();
      } catch {}
    }
  };
  const makeEvent = (el, type, init) => {
    const view = viewOf(el);
    const Ctor = view.Event || Event;
    return new Ctor(type, Object.assign({ bubbles: true, cancelable: true }, init || {}));
  };
  const makeMouse = (el, type, init) => {
    const view = viewOf(el);
    const Ctor = view.MouseEvent || MouseEvent;
    return new Ctor(type, Object.assign({ bubbles: true, cancelable: true, view, button: 0 }, init || {}));
  };
  const makePointer = (el, type, init) => {
    const view = viewOf(el);
    const Ctor = view.PointerEvent || view.MouseEvent || MouseEvent;
    return new Ctor(type, Object.assign({ bubbles: true, cancelable: true, view, button: 0 }, init || {}));
  };
  const makeInput = (el, type, inputType, data) => {
    const view = viewOf(el);
    const init = { bubbles: true, cancelable: true, inputType: inputType || 'insertText', data: data == null ? null : String(data) };
    try {
      const Ctor = view.InputEvent || InputEvent;
      return new Ctor(type, init);
    } catch {
      return makeEvent(el, type, {});
    }
  };
  const fireChange = (el) => {
    el.dispatchEvent(makeEvent(el, 'change', {}));
  };
  const fireInput = (el, inputType, data) => {
    el.dispatchEvent(makeInput(el, 'beforeinput', inputType, data));
    el.dispatchEvent(makeInput(el, 'input', inputType, data));
    fireChange(el);
  };
  const setNativeValue = (el, value) => {
    const view = viewOf(el);
    let proto = null;
    if (el.tagName === 'INPUT') proto = view.HTMLInputElement && view.HTMLInputElement.prototype;
    else if (el.tagName === 'TEXTAREA') proto = view.HTMLTextAreaElement && view.HTMLTextAreaElement.prototype;
    else if (el.tagName === 'SELECT') proto = view.HTMLSelectElement && view.HTMLSelectElement.prototype;
    const desc = proto && Object.getOwnPropertyDescriptor(proto, 'value');
    if (desc && desc.set) desc.set.call(el, String(value));
    else el.value = String(value);
  };
  const setNativeChecked = (el, value) => {
    const view = viewOf(el);
    const proto = view.HTMLInputElement && view.HTMLInputElement.prototype;
    const desc = proto && Object.getOwnPropertyDescriptor(proto, 'checked');
    if (desc && desc.set) desc.set.call(el, !!value);
    else el.checked = !!value;
  };
  const pageText = (budget) => {
    if (!budget || budget <= 0) return '';
    const parts = [];
    const addDoc = (doc, depth) => {
      if (!doc || depth > 2 || parts.join(' ').length >= budget) return;
      try {
        const body = doc.body || doc.documentElement;
        const raw = body ? (body.innerText || body.textContent || '') : '';
        const text = squash(raw.slice(0, budget * 3));
        if (text) parts.push(text);
      } catch {}
      let frames = [];
      try {
        frames = [...doc.querySelectorAll('iframe')].slice(0, 6);
      } catch {}
      for (const frame of frames) {
        try {
          if (frame.contentDocument) addDoc(frame.contentDocument, depth + 1);
        } catch {}
      }
    };
    addDoc(document, 0);
    return clip(parts.join(' '), budget);
  };
  const pageSquashedText = (budget) => {
    const parts = [];
    let used = 0;
    const addDoc = (doc, depth) => {
      if (!doc || depth > 2 || used >= budget) return;
      try {
        const body = doc.body || doc.documentElement;
        const raw = body ? (body.innerText || body.textContent || '') : '';
        if (raw) {
          const text = squash(raw.slice(0, budget * 3));
          if (text) {
            parts.push(text);
            used += text.length + 1;
          }
        }
      } catch {}
      let frames = [];
      try {
        frames = [...doc.querySelectorAll('iframe')].slice(0, 6);
      } catch {}
      for (const frame of frames) {
        try {
          if (frame.contentDocument) addDoc(frame.contentDocument, depth + 1);
        } catch {}
      }
    };
    addDoc(document, 0);
    return clip(parts.join(' '), budget);
  };
  const scrollState = () => {
    const root = document.documentElement;
    const body = document.body;
    const maxX = Math.max(0, (root ? root.scrollWidth : 0) - window.innerWidth, (body ? body.scrollWidth : 0) - window.innerWidth);
    const maxY = Math.max(0, (root ? root.scrollHeight : 0) - window.innerHeight, (body ? body.scrollHeight : 0) - window.innerHeight);
    return { x: Math.round(window.scrollX || 0), y: Math.round(window.scrollY || 0), maxX: Math.round(maxX), maxY: Math.round(maxY) };
  };
  const inViewport = (rect) => rect.x < window.innerWidth && rect.y < window.innerHeight && rect.x + rect.w > 0 && rect.y + rect.h > 0;
  const refFor = (el) => {
    for (const [ref, held] of refs) {
      if (held === el) return ref;
    }
    return null;
  };

  let cursorTheme = { primary: '#2563eb', background: '#ffffff' };
  let cursorHost = null;
  let cursorEl = null;
  let cursorPingLayer = null;
  let cursorVisible = false;
  let cursorActive = false;
  let cursorIdleTimer = null;
  let humanActiveUntil = 0;
  let cursorPoint = { x: 0, y: 0 };
  let cursorObserversInstalled = false;

  const cursorController = () => {
    if (typeof performance !== 'undefined' && performance.now() < humanActiveUntil) return 'human';
    return cursorVisible ? 'agent' : 'none';
  };
  const cursorOpacity = () => {
    if (!cursorVisible) return 0;
    if (cursorActive) return 1;
    return cursorController() === 'human' ? 0.18 : 0.35;
  };
  const applyCursorOpacity = () => {
    if (cursorEl) cursorEl.style.opacity = String(cursorOpacity());
  };
  const applyCursorTheme = () => {
    if (!cursorHost) return;
    cursorHost.style.setProperty('--zeron-cursor-primary', cursorTheme.primary);
    cursorHost.style.setProperty('--zeron-cursor-bg', cursorTheme.background);
    cursorHost.style.setProperty('--zeron-cursor-ping', colorWithAlpha(cursorTheme.primary, 0.26));
  };
  const bringCursorToFront = () => {
    if (!cursorHost || !cursorHost.isConnected) return;
    try {
      if (typeof cursorHost.showPopover !== 'function') return;
      if (cursorHost.matches(':popover-open')) cursorHost.hidePopover();
      cursorHost.showPopover();
    } catch {}
  };
  const raiseCursor = () => {
    if (!cursorVisible) return;
    bringCursorToFront();
  };
  const installCursor = () => {
    if (cursorHost) return;
    if (!document.documentElement) return;
    const pageStyle = document.createElement('style');
    pageStyle.setAttribute('data-zeron-agent-cursor-style', '');
    pageStyle.textContent = '[data-zeron-agent-cursor-layer]::backdrop{display:none!important}';
    document.documentElement.appendChild(pageStyle);
    const host = document.createElement('div');
    host.setAttribute('aria-hidden', 'true');
    host.setAttribute('data-zeron-agent-cursor-layer', '');
    host.popover = 'manual';
    host.style.cssText =
      'all:initial;display:block;position:fixed;inset:0;width:100vw;height:100vh;pointer-events:none;border:0;padding:0;margin:0;background:transparent;overflow:hidden;z-index:2147483647;';
    let root = host;
    try {
      root = host.attachShadow ? host.attachShadow({ mode: 'closed' }) : host;
    } catch {}
    const style = document.createElement('style');
    style.textContent =
      '.cursor{position:absolute;left:0;top:0;width:20px;height:20px;pointer-events:none;opacity:0;transform:translate3d(-100px,-100px,0);transition:transform 150ms ease-out,opacity 150ms ease-out;filter:drop-shadow(0 1px 2px rgba(0,0,0,.22));will-change:transform,opacity}' +
      '.cursor svg{display:block;width:20px;height:20px;transform:translate(-2px,-2px);overflow:visible}' +
      '.ping{position:absolute;left:0;top:0;width:18px;height:18px;margin-left:-9px;margin-top:-9px;border-radius:999px;pointer-events:none;background:var(--zeron-cursor-ping);animation:zeron-agent-ping 720ms cubic-bezier(.16,1,.3,1) forwards}' +
      '@keyframes zeron-agent-ping{0%{opacity:.9;transform:scale(.75)}45%,100%{opacity:0;transform:scale(2.1)}}' +
      '@media (prefers-reduced-motion:reduce){.cursor{transition:none!important}.ping{display:none!important}}';
    root.appendChild(style);
    const layer = document.createElement('div');
    layer.style.cssText = 'position:absolute;inset:0;pointer-events:none;';
    const pingLayer = document.createElement('div');
    pingLayer.style.cssText = 'position:absolute;inset:0;pointer-events:none;';
    const cursor = document.createElement('div');
    cursor.className = 'cursor';
    const ns = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(ns, 'svg');
    svg.setAttribute('width', '20');
    svg.setAttribute('height', '20');
    svg.setAttribute('viewBox', '0 0 24 24');
    const path = document.createElementNS(ns, 'path');
    path.setAttribute('d', 'M4.037 4.688a.495.495 0 0 1 .651-.651l16 6.5a.5.5 0 0 1-.063.947l-6.124 1.58a2 2 0 0 0-1.438 1.435l-1.579 6.126a.5.5 0 0 1-.947.063z');
    path.setAttribute('fill', 'var(--zeron-cursor-bg, #ffffff)');
    path.setAttribute('stroke', 'var(--zeron-cursor-primary, #2563eb)');
    path.setAttribute('stroke-width', '2');
    path.setAttribute('stroke-linecap', 'round');
    path.setAttribute('stroke-linejoin', 'round');
    svg.appendChild(path);
    cursor.appendChild(svg);
    layer.appendChild(pingLayer);
    layer.appendChild(cursor);
    root.appendChild(layer);
    cursorEl = cursor;
    cursorPingLayer = pingLayer;
    cursorHost = host;
    applyCursorTheme();
    document.documentElement.appendChild(host);
    if (!cursorObserversInstalled) {
      cursorObserversInstalled = true;
      try {
        const observer = new MutationObserver(() => raiseCursor());
        observer.observe(document, { subtree: true, attributes: true, attributeFilter: ['open'] });
      } catch {}
      document.addEventListener('toggle', (event) => {
        if (event.target === cursorHost) return;
        if (event.newState === 'open') raiseCursor();
      }, true);
      document.addEventListener('fullscreenchange', raiseCursor);
      const noteHuman = (event) => {
        if (!event.isTrusted) return;
        humanActiveUntil = performance.now() + CURSOR_HUMAN_MS;
        if (!cursorActive) applyCursorOpacity();
      };
      for (const type of ['pointerdown', 'pointermove', 'keydown', 'wheel']) {
        window.addEventListener(type, noteHuman, true);
      }
    }
  };
  const setCursorTheme = (theme) => {
    if (theme && typeof theme === 'object') {
      cursorTheme = {
        primary: typeof theme.primary === 'string' && theme.primary ? theme.primary : cursorTheme.primary,
        background: typeof theme.background === 'string' && theme.background ? theme.background : cursorTheme.background,
      };
      applyCursorTheme();
    }
    return cursorTheme;
  };
  const cursorClock = () => {
    if (cursorIdleTimer != null) clearTimeout(cursorIdleTimer);
    cursorIdleTimer = setTimeout(() => {
      cursorIdleTimer = null;
      cursorActive = false;
      applyCursorOpacity();
    }, CURSOR_IDLE_MS);
  };
  const moveCursorTo = (point) => {
    installCursor();
    if (!cursorEl) return null;
    const wasVisible = cursorVisible;
    const x = Math.round(Number(point && point.x) || 0);
    const y = Math.round(Number(point && point.y) || 0);
    cursorPoint = { x, y };
    cursorVisible = true;
    cursorActive = true;
    humanActiveUntil = 0;
    if (!wasVisible) {
      cursorEl.style.transition = 'none';
      cursorEl.style.transform = `translate3d(${x}px, ${y}px, 0)`;
      void cursorEl.offsetWidth;
      cursorEl.style.transition = '';
    } else {
      cursorEl.style.transform = `translate3d(${x}px, ${y}px, 0)`;
    }
    applyCursorOpacity();
    if (cursorHost) {
      try {
        if (typeof cursorHost.showPopover === 'function' && !cursorHost.matches(':popover-open')) {
          cursorHost.showPopover();
        }
      } catch {}
    }
    cursorClock();
    return cursorPoint;
  };
  const clickCursorAt = (point) => {
    const at = moveCursorTo(point);
    if (!at || !cursorPingLayer) return at;
    try {
      const ping = document.createElement('span');
      ping.className = 'ping';
      ping.style.left = `${at.x}px`;
      ping.style.top = `${at.y}px`;
      cursorPingLayer.appendChild(ping);
      const remove = () => ping.remove();
      ping.addEventListener('animationend', remove, { once: true });
      setTimeout(remove, 900);
    } catch {}
    return at;
  };

  const meta = () => ({
    url: location.href,
    title: document.title,
    readyState: document.readyState,
    loading: document.readyState !== 'complete',
    viewport: { w: Math.round(window.innerWidth), h: Math.round(window.innerHeight) },
    scroll: scrollState(),
    controller: cursorController(),
    cursor: { x: cursorPoint.x, y: cursorPoint.y, visible: cursorVisible, active: cursorActive },
  });

  const snapshot = (opts) => {
    opts = opts || {};
    const maxNodes = Math.max(1, Math.min(800, Number(opts.max_nodes) || 250));
    const wantText = opts.include_text !== false;
    const textChars = Math.max(0, Math.min(MAX_TEXT, opts.text_chars == null ? 6000 : Number(opts.text_chars)));
    generation += 1;
    const gen = generation;
    refs.clear();
    seq = 0;
    const nodes = [];
    const depths = [];
    let truncated = false;
    let visited = 0;
    const active = document.activeElement;

    const consider = (el, offset, frameUrl, depth) => {
      const tag = el.tagName;
      if (SKIP.has(tag)) return false;
      if (tag === 'INPUT' && (el.getAttribute('type') || '').toLowerCase() === 'hidden') return false;
      const role = roleOf(el);
      const interactive = INTERACTIVE_TAGS.has(tag) || INTERACTIVE_ROLES.has(role)
        || el.isContentEditable || (el.hasAttribute('tabindex') && el.tabIndex >= 0);
      const structural = STRUCTURAL_TAGS.has(tag) || STRUCTURAL_ROLES.has(role);
      if (!interactive && !structural) return false;
      if (!isVisible(el)) return false;
      if (nodes.length >= maxNodes) {
        truncated = true;
        return true;
      }
      const ref = 'z' + gen + '-e' + (++seq);
      refs.set(ref, el);
      const rec = {
        ref,
        tag: tag.toLowerCase(),
        role,
        name: accessibleName(el, role),
        rect: rectOf(el, offset),
      };
      if (inViewport(rec.rect)) rec.in_viewport = true;
      if (active === el) rec.focused = true;
      if (frameUrl) rec.frame = frameUrl;
      const selector = selectorOf(el);
      if (selector) rec.selector = selector;
      if (interactive) {
        const type = (el.getAttribute('type') || '').toLowerCase();
        if (type) rec.type = type;
        const placeholder = el.getAttribute('placeholder');
        if (placeholder) rec.placeholder = clip(squash(placeholder), 120);
        if (tag === 'A') {
          const href = el.getAttribute('href');
          if (href) rec.href = scrubUrl(href);
        }
        if (tag === 'SELECT') {
          rec.options = [...el.options].slice(0, 40).map((o) => ({
            value: clip(o.value, 120),
            label: clip(squash(o.textContent || ''), 120),
            selected: o.selected,
            disabled: o.disabled,
          }));
          if (el.options.length > 40) rec.options_truncated = true;
        }
        const value = fieldValue(el);
        if (value !== null) rec.value = value;
        const checked = checkedOf(el);
        if (checked !== null) rec.checked = checked;
        if (el.disabled || el.getAttribute('aria-disabled') === 'true') rec.disabled = true;
        if (el.required || el.getAttribute('aria-required') === 'true') rec.required = true;
        if (el.readOnly || el.getAttribute('aria-readonly') === 'true') rec.readonly = true;
        if (el.getAttribute('aria-expanded') != null) rec.expanded = el.getAttribute('aria-expanded') === 'true';
        if (el.getAttribute('aria-pressed') != null) rec.pressed = el.getAttribute('aria-pressed') === 'true';
        if (el.multiple) rec.multiple = true;
      } else {
        const raw = String(el.innerText || el.textContent || '');
        const text = clip(squash(raw.slice(0, 600)), 240);
        if (text && text !== rec.name) rec.text = text;
      }
      nodes.push(rec);
      depths.push(depth);
      return true;
    };

    const walk = (root, offset, frameUrl, depth) => {
      if (!root || depth > 50 || nodes.length >= maxNodes) {
        if (nodes.length >= maxNodes) truncated = true;
        return;
      }
      let children = [];
      try {
        children = [...root.children];
      } catch {
        return;
      }
      for (const el of children) {
        const tag = el.tagName;
        if (SKIP.has(tag)) continue;
        if (el !== document.body && el.matches && el.matches('[hidden], [inert], [aria-hidden="true"]')) continue;
        visited += 1;
        if (visited > 12000) {
          truncated = true;
          return;
        }
        const frame = tag === 'IFRAME' ? scrubUrl(el.getAttribute('src')) : frameUrl;
        consider(el, offset, frame, depth);
        if (nodes.length >= maxNodes) {
          truncated = true;
          return;
        }
        if (tag === 'IFRAME') {
          try {
            const doc = el.contentDocument;
            if (doc && doc.body) {
              const r = el.getBoundingClientRect();
              const next = {
                x: (offset ? offset.x : 0) + r.left + (el.clientLeft || 0),
                y: (offset ? offset.y : 0) + r.top + (el.clientTop || 0),
              };
              walk(doc.body, next, scrubUrl(el.getAttribute('src')) || frame, depth + 1);
            }
          } catch {}
          continue;
        }
        try {
          if (el.shadowRoot) {
            walk(el.shadowRoot, offset, frameUrl, depth + 1);
          }
        } catch {}
        walk(el, offset, frameUrl, depth + 1);
      }
    };

    walk(document.body || document.documentElement, { x: 0, y: 0 }, null, 0);
    let focused = null;
    if (active && active !== document.body && active !== document.documentElement) {
      const tag = active.tagName.toLowerCase();
      const role = roleOf(active);
      focused = {
        ref: refFor(active),
        tag,
        role,
        name: accessibleName(active, role),
      };
      const value = fieldValue(active);
      if (value !== null) focused.value = value;
      const checked = checkedOf(active);
      if (checked !== null) focused.checked = checked;
    }
    const treeLines = [];
    const stack = [];
    for (let i = 0; i < nodes.length; i++) {
      const node = nodes[i];
      const depth = depths[i] || 0;
      while (stack.length && stack[stack.length - 1] >= depth) stack.pop();
      const indent = '  '.repeat(Math.min(stack.length, 20));
      let line = `${indent}- ${node.role || node.tag}`;
      if (node.name) line += ` ${JSON.stringify(node.name)}`;
      line += ` [ref=${node.ref}]`;
      if (node.type) line += ` [type=${node.type}]`;
      if (node.placeholder) line += ` [placeholder=${JSON.stringify(node.placeholder)}]`;
      if (node.value !== undefined) line += ` [value=${JSON.stringify(node.value)}]`;
      if (node.checked !== undefined) line += node.checked ? ' [checked]' : ' [unchecked]';
      if (node.disabled) line += ' [disabled]';
      if (node.required) line += ' [required]';
      if (node.readonly) line += ' [readonly]';
      if (node.focused) line += ' [focused]';
      if (node.expanded !== undefined) line += ` [expanded=${node.expanded}]`;
      if (node.pressed !== undefined) line += ` [pressed=${node.pressed}]`;
      if (node.multiple) line += ' [multiple]';
      if (node.href) line += ` [href=${JSON.stringify(node.href)}]`;
      if (node.frame) line += ` [frame=${JSON.stringify(node.frame)}]`;
      if (node.options && node.options.length) {
        const options = node.options.slice(0, 12).map((item) => item.label || item.value).join(', ');
        line += ` [options=${JSON.stringify(clip(options, 160))}]`;
      }
      line += ` [box=${node.rect.x},${node.rect.y},${node.rect.w},${node.rect.h}]`;
      if (node.text) line += `: ${JSON.stringify(clip(node.text, 140))}`;
      treeLines.push(line);
      stack.push(depth);
    }
    let accessibilityTree = treeLines.join('\n');
    if (accessibilityTree.length > 30000) {
      accessibilityTree = clip(accessibilityTree, 30000);
      truncated = true;
    }
    const out = meta();
    out.generation = gen;
    out.focused = focused;
    out.nodes = nodes;
    out.accessibility_tree = accessibilityTree;
    out.text = wantText ? pageText(textChars) : null;
    out.console_entries = [...consoleEntries];
    out.network_entries = [...networkEntries];
    out.resource_entries = resourceEntries();
    out.truncated = truncated;
    return out;
  };

  const findText = (needle) => {
    const wanted = squash(needle).toLowerCase();
    if (!wanted) return null;
    const all = document.querySelectorAll(
      'a,button,input,select,textarea,label,summary,option,[role],[contenteditable],[tabindex],h1,h2,h3,h4,h5,h6'
    );
    let best = null;
    let bestScore = 0;
    for (const el of all) {
      if (!isVisible(el)) continue;
      const role = roleOf(el);
      const name = squash(accessibleName(el, role)).toLowerCase();
      const text = squash(el.innerText || el.textContent || el.value || '').toLowerCase();
      if (text.length > 240) continue;
      let score = 0;
      if (name === wanted) score = 4;
      else if (text === wanted) score = 3;
      else if (name.includes(wanted)) score = 2;
      else if (text.includes(wanted)) score = 1;
      if (!score) continue;
      if (INTERACTIVE_TAGS.has(el.tagName) || INTERACTIVE_ROLES.has(role)) score += 2;
      if (score > bestScore) {
        best = el;
        bestScore = score;
      }
    }
    return best;
  };
  const optionsWithLocator = (opts) => {
    opts = opts || {};
    const locator = opts.locator != null ? String(opts.locator).trim() : '';
    if (!locator) return opts;
    const next = Object.assign({}, opts);
    if (/^aria-ref=/i.test(locator)) next.ref = locator.replace(/^aria-ref=/i, '');
    else if (/^ref=/i.test(locator)) next.ref = locator.replace(/^ref=/i, '');
    else if (/^text=/i.test(locator)) {
      let text = locator.slice(5).trim();
      if ((text.startsWith('"') && text.endsWith('"')) || (text.startsWith("'") && text.endsWith("'"))) {
        text = text.slice(1, -1);
      }
      next.text = text;
    } else if (/^css=/i.test(locator)) next.selector = locator.slice(4);
    else next.selector = locator;
    return next;
  };
  const hasElementTarget = (opts) => opts.ref != null || opts.selector != null || opts.text != null;
  const centerOf = (el) => {
    const rect = el.getBoundingClientRect();
    return { x: rect.left + rect.width / 2, y: rect.top + rect.height / 2 };
  };
  const resolve = (opts, allowActive) => {
    opts = optionsWithLocator(opts);
    if (opts.ref != null && String(opts.ref) !== '') {
      const ref = String(opts.ref);
      const el = refs.get(ref);
      if (!el) throw new Error('Unknown or stale ref "' + ref + '". Take a fresh browser_snapshot, because refs reset on every snapshot and navigation.');
      if (!el.isConnected) throw new Error('Ref "' + ref + '" is no longer on the page. Take a fresh browser_snapshot.');
      return el;
    }
    if (opts.selector != null && String(opts.selector) !== '') {
      let el = null;
      try {
        el = document.querySelector(String(opts.selector));
      } catch (error) {
        throw new Error('Invalid CSS selector: ' + error.message);
      }
      if (!el) throw new Error('No element matches selector "' + String(opts.selector) + '". Take a fresh browser_snapshot.');
      return el;
    }
    if (opts.text != null && String(opts.text) !== '') {
      const el = findText(String(opts.text));
      if (!el) throw new Error('No visible element matches text "' + String(opts.text) + '". Take a fresh browser_snapshot.');
      return el;
    }
    if (allowActive) {
      const active = document.activeElement;
      if (active && active !== document.body && active !== document.documentElement) return active;
    }
    throw new Error('Provide ref, locator, selector or text for the target element.');
  };
  const describeTarget = (el) => {
    const role = roleOf(el);
    return {
      tag: el.tagName.toLowerCase(),
      role,
      name: accessibleName(el, role),
      ref: refFor(el),
    };
  };
  const pointTarget = (opts, allowPoint) => {
    opts = optionsWithLocator(opts);
    if (opts.x != null || opts.y != null) {
      if (!allowPoint) throw new Error('Coordinates are not accepted for this action.');
      const x = Number(opts.x);
      const y = Number(opts.y);
      if (!Number.isFinite(x) || !Number.isFinite(y)) throw new Error('x and y must both be numbers.');
      let target = null;
      try {
        target = document.elementFromPoint(x, y) || document.body;
      } catch {
        target = document.body;
      }
      const desc = target && target !== document.body
        ? describeTarget(target)
        : { tag: 'point', x: Math.round(x), y: Math.round(y) };
      return { point: { x, y }, target, desc, coordinate: true };
    }
    const target = resolve(opts, false);
    scrollIntoView(target);
    return { point: centerOf(target), target, desc: describeTarget(target), coordinate: false };
  };
  const BUTTONS = {
    left: { button: 0, buttons: 1 },
    middle: { button: 1, buttons: 4 },
    right: { button: 2, buttons: 2 },
  };
  const clickSequence = (el, point, buttonName, count) => {
    if (!el) return;
    const info = BUTTONS[buttonName] || BUTTONS.left;
    const at = { clientX: point.x, clientY: point.y };
    el.dispatchEvent(makePointer(el, 'pointerover', at));
    el.dispatchEvent(makeMouse(el, 'mouseover', at));
    el.dispatchEvent(makeMouse(el, 'mouseenter', Object.assign({ bubbles: false }, at)));
    el.dispatchEvent(makeMouse(el, 'mousemove', at));
    for (let i = 1; i <= count; i++) {
      const detail = Object.assign({ detail: i, button: info.button, buttons: info.buttons }, at);
      el.dispatchEvent(makePointer(el, 'pointerdown', detail));
      el.dispatchEvent(makeMouse(el, 'mousedown', detail));
      el.dispatchEvent(makePointer(el, 'pointerup', Object.assign({}, detail, { buttons: 0 })));
      el.dispatchEvent(makeMouse(el, 'mouseup', Object.assign({}, detail, { buttons: 0 })));
      if (buttonName === 'left') {
        if (i === 1 && typeof el.click === 'function') {
          el.click();
        } else {
          el.dispatchEvent(makeMouse(el, 'click', Object.assign({}, detail, { detail: i })));
        }
      }
    }
    if (buttonName === 'left' && count >= 2) {
      el.dispatchEvent(makeMouse(el, 'dblclick', Object.assign({}, at, { detail: 2, button: 0 })));
    } else if (buttonName === 'right') {
      el.dispatchEvent(makeMouse(el, 'contextmenu', Object.assign({}, at, { detail: 1, button: 2 })));
    } else if (buttonName === 'middle') {
      el.dispatchEvent(makeMouse(el, 'auxclick', Object.assign({}, at, { detail: 1, button: 1 })));
    }
  };
  const resolveSpec = (spec) => {
    if (spec == null || spec === '') throw new Error('Drag needs a source and a target.');
    if (typeof spec === 'object' && spec.nodeType === 1) return spec;
    const raw = String(spec).trim();
    if (!raw) throw new Error('Drag needs a source and a target.');
    if (refs.has(raw)) {
      const el = refs.get(raw);
      if (!el.isConnected) throw new Error('Ref "' + raw + '" is no longer on the page. Take a fresh browser_snapshot.');
      return el;
    }
    if (/^aria-ref=/i.test(raw)) return resolve({ ref: raw.replace(/^aria-ref=/i, '') }, false);
    if (/^ref=/i.test(raw)) return resolve({ ref: raw.replace(/^ref=/i, '') }, false);
    if (/^text=/i.test(raw)) {
      let text = raw.slice(5).trim();
      if ((text.startsWith('"') && text.endsWith('"')) || (text.startsWith("'") && text.endsWith("'"))) {
        text = text.slice(1, -1);
      }
      return resolve({ text }, false);
    }
    if (/^css=/i.test(raw)) return resolve({ selector: raw.slice(4) }, false);
    try {
      const found = document.querySelector(raw);
      if (found) return found;
    } catch {}
    return resolve({ text: raw }, false);
  };
  const dragEvent = (el, type, dataTransfer, point) => {
    const view = viewOf(el);
    const init = { bubbles: true, cancelable: true, dataTransfer, clientX: point.x, clientY: point.y };
    try {
      const Ctor = view.DragEvent || view.MouseEvent || MouseEvent;
      return new Ctor(type, init);
    } catch {
      return makeMouse(el, type, { clientX: point.x, clientY: point.y });
    }
  };
  let activeDrag = null;
  const startDrag = (source, target, point) => {
    let dataTransfer = null;
    try {
      const view = viewOf(source);
      if (view.DataTransfer) dataTransfer = new view.DataTransfer();
    } catch {}
    const at = { clientX: point.x, clientY: point.y };
    source.dispatchEvent(makePointer(source, 'pointerdown', Object.assign({ buttons: 1 }, at)));
    source.dispatchEvent(makeMouse(source, 'mousedown', Object.assign({ buttons: 1 }, at)));
    source.dispatchEvent(dragEvent(source, 'dragstart', dataTransfer, point));
    activeDrag = { source, target, dataTransfer };
  };
  const finishDrag = () => {
    if (!activeDrag) throw new Error('No drag is in progress. Start the drag with phase "down" first.');
    const { source, target, dataTransfer } = activeDrag;
    const point = centerOf(target);
    const at = { clientX: point.x, clientY: point.y };
    for (let i = 0; i < 5; i++) {
      target.dispatchEvent(makePointer(target, 'pointermove', at));
      target.dispatchEvent(makeMouse(target, 'mousemove', at));
    }
    target.dispatchEvent(dragEvent(target, 'dragenter', dataTransfer, point));
    for (let i = 0; i < 3; i++) {
      target.dispatchEvent(dragEvent(target, 'dragover', dataTransfer, point));
    }
    target.dispatchEvent(dragEvent(target, 'drop', dataTransfer, point));
    target.dispatchEvent(makePointer(target, 'pointerup', at));
    target.dispatchEvent(makeMouse(target, 'mouseup', at));
    source.dispatchEvent(dragEvent(source, 'dragend', dataTransfer, point));
    activeDrag = null;
  };

  const writeValue = (el, value, action) => {
    const tag = el.tagName;
    if (tag === 'SELECT') throw new Error('Use the select action for <select> elements.');
    if (tag === 'INPUT') {
      const type = (el.getAttribute('type') || el.type || 'text').toLowerCase();
      if (type === 'file') throw new Error('File inputs need the native file picker; ask the person to choose the file.');
      if (type === 'checkbox' || type === 'radio') throw new Error('Use check, uncheck or click for checkboxes and radio buttons.');
    }
    if (tag === 'INPUT' || tag === 'TEXTAREA') {
      const next = action === 'type' ? String(el.value || '') + String(value) : String(value);
      el.dispatchEvent(makeInput(el, 'beforeinput', action === 'type' ? 'insertText' : 'insertReplacementText', value));
      setNativeValue(el, next);
      el.dispatchEvent(makeInput(el, 'input', action === 'type' ? 'insertText' : 'insertReplacementText', value));
      fireChange(el);
      return fieldValue(el);
    }
    if (el.isContentEditable) {
      const view = viewOf(el);
      focusElement(el);
      if (action === 'fill') {
        el.textContent = String(value);
        el.dispatchEvent(makeInput(el, 'input', 'insertReplacementText', value));
        fireChange(el);
      } else {
        let inserted = false;
        try {
          inserted = view.document.execCommand('insertText', false, String(value));
        } catch {}
        if (!inserted) {
          el.textContent = String(el.textContent || '') + String(value);
          el.dispatchEvent(makeInput(el, 'input', 'insertText', value));
        }
        fireChange(el);
      }
      return fieldValue(el);
    }
    throw new Error('This element is not an editable field.');
  };
  const focusElement = (el) => {
    try {
      el.focus({ preventScroll: false });
    } catch {
      try {
        el.focus();
      } catch {}
    }
    if (docOf(el).activeElement !== el && el.dispatchEvent) {
      el.dispatchEvent(makeEvent(el, 'focusin', {}));
    }
  };

  const KEY_CODES = {
    Enter: 13, Escape: 27, Tab: 9, ' ': 32, Backspace: 8, Delete: 46,
    ArrowUp: 38, ArrowDown: 40, ArrowLeft: 37, ArrowRight: 39,
  };
  const keyCode = (key) => {
    if (KEY_CODES[key]) return KEY_CODES[key];
    if (key.length === 1) return key.toUpperCase().charCodeAt(0);
    return 0;
  };
  const keyCodeName = (key) => {
    if (key.length === 1) {
      if (/[a-z]/i.test(key)) return 'Key' + key.toUpperCase();
      if (/[0-9]/.test(key)) return 'Digit' + key;
    }
    return key;
  };
  const focusables = (doc) => {
    return [...doc.querySelectorAll(
      'a[href],button,input:not([type="hidden"]),select,textarea,summary,[tabindex],[contenteditable]'
    )].filter((el) => !el.disabled && el.getAttribute('aria-disabled') !== 'true' && el.tabIndex >= 0 && isVisible(el));
  };
  const moveFocus = (from, backwards) => {
    const doc = docOf(from);
    const list = focusables(doc);
    if (!list.length) return null;
    const at = list.indexOf(from);
    let next;
    if (at < 0) next = backwards ? list[list.length - 1] : list[0];
    else next = list[(at + (backwards ? -1 : 1) + list.length) % list.length];
    focusElement(next);
    return next;
  };
  const keyboardEvent = (el, kind, key, modifiers) => {
    const view = viewOf(el);
    const Ctor = view.KeyboardEvent || KeyboardEvent;
    const mods = modifiers || {};
    const code = keyCode(key);
    const init = Object.assign({
      key,
      code: keyCodeName(key),
      keyCode: code,
      which: code,
      charCode: key.length === 1 ? key.charCodeAt(0) : 0,
      bubbles: true,
      cancelable: true,
      view,
    }, mods);
    const event = new Ctor(kind, init);
    try {
      Object.defineProperty(event, 'keyCode', { value: code });
      Object.defineProperty(event, 'which', { value: code });
      if (kind === 'keypress') Object.defineProperty(event, 'charCode', { value: init.charCode });
    } catch {}
    return event;
  };
  const typeText = (el, text) => {
    const value = String(text == null ? '' : text);
    const tag = el.tagName;
    if (tag === 'SELECT') throw new Error('Use the select action for <select> elements.');
    if (tag === 'INPUT') {
      const type = (el.getAttribute('type') || el.type || 'text').toLowerCase();
      if (type === 'file') throw new Error('File inputs need the native file picker; ask the person to choose the file.');
      if (type === 'checkbox' || type === 'radio') throw new Error('Use check, uncheck or click for checkboxes and radio buttons.');
    }
    const editable = tag === 'INPUT' || tag === 'TEXTAREA' || el.isContentEditable;
    if (!editable) throw new Error('This element is not an editable field.');
    const view = viewOf(el);
    for (const ch of value) {
      const down = keyboardEvent(el, 'keydown', ch, {});
      const allowed = el.dispatchEvent(down);
      if (allowed && !down.defaultPrevented) {
        el.dispatchEvent(keyboardEvent(el, 'keypress', ch, {}));
        const before = makeInput(el, 'beforeinput', 'insertText', ch);
        if (el.dispatchEvent(before) && !before.defaultPrevented) {
          if (tag === 'INPUT' || tag === 'TEXTAREA') {
            const max = Number(el.maxLength);
            if (!(max >= 0 && String(el.value || '').length >= max)) {
              setNativeValue(el, String(el.value || '') + ch);
              el.dispatchEvent(makeInput(el, 'input', 'insertText', ch));
            }
          } else {
            let inserted = false;
            try {
              inserted = !!view.document.execCommand && view.document.execCommand('insertText', false, ch);
            } catch {}
            if (!inserted) {
              el.textContent = String(el.textContent || '') + ch;
              el.dispatchEvent(makeInput(el, 'input', 'insertText', ch));
            }
          }
        }
      }
      el.dispatchEvent(keyboardEvent(el, 'keyup', ch, {}));
    }
    fireChange(el);
    return fieldValue(el);
  };

  const selectOptions = (el, opts) => {
    const options = [...el.options];
    if (!options.length) throw new Error('This <select> has no options.');
    const multiple = !!el.multiple;
    if (Array.isArray(opts.values) && opts.values.length === 0) {
      for (const option of options) option.selected = false;
      if (!multiple) el.selectedIndex = -1;
      el.dispatchEvent(makeInput(el, 'input', 'insertReplacementText', ''));
      fireChange(el);
      return { values: [], labels: [] };
    }
    let wanted = [];
    if (Array.isArray(opts.values)) wanted = opts.values.map((v) => String(v));
    else if (Array.isArray(opts.value)) wanted = opts.value.map((v) => String(v));
    else if (opts.value != null) wanted = [String(opts.value)];
    else if (opts.label != null) wanted = [String(opts.label)];
    else if (opts.index != null) {
      const index = Number(opts.index);
      if (!Number.isInteger(index) || index < 0 || index >= options.length) {
        throw new Error('Option index ' + opts.index + ' is outside 0 to ' + (options.length - 1) + '.');
      }
      wanted = [String(options[index].value)];
    } else {
      throw new Error('Provide value, label or index for select.');
    }
    if (!multiple && wanted.length > 1) throw new Error('This <select> accepts one option at a time.');
    const byLabel = opts.label != null && opts.value == null;
    const picked = [];
    for (const want of wanted) {
      const lower = squash(want).toLowerCase();
      let found = null;
      if (!byLabel) found = options.find((o) => o.value === want) || null;
      if (!found && opts.by !== 'value') {
        found = options.find((o) => squash(o.textContent || '').toLowerCase() === lower) || null;
      }
      if (!found) {
        const available = options.slice(0, 20).map((o) => `${clip(squash(o.textContent || ''), 80)} (${clip(o.value, 80)})`).join(', ');
        throw new Error('No option matches "' + want + '". Available: ' + available);
      }
      picked.push(found);
    }
    for (const option of options) option.selected = false;
    for (const option of picked) option.selected = true;
    if (!multiple) el.selectedIndex = options.indexOf(picked[0]);
    el.dispatchEvent(makeInput(el, 'input', 'insertReplacementText', ''));
    fireChange(el);
    return {
      values: picked.map((o) => clip(o.value, 120)),
      labels: picked.map((o) => clip(squash(o.textContent || ''), 120)),
    };
  };

  const act = (opts) => {
    opts = optionsWithLocator(opts || {});
    const action = String(opts.action || '').toLowerCase();
    const phase = String(opts.phase || '').toLowerCase();
    const moveOnly = phase === 'move';
    let target = null;
    let desc = null;
    if (action === 'click' || action === 'hover') {
      const info = pointTarget(opts, true);
      target = info.target;
      desc = info.desc;
      if (action === 'click' && !moveOnly && target) {
        if (target.disabled || target.getAttribute('aria-disabled') === 'true') {
          throw new Error('That element is disabled.');
        }
        const type = (target.getAttribute('type') || '').toLowerCase();
        if (target.tagName === 'INPUT' && type === 'file') {
          throw new Error('File inputs need the native file picker; ask the person to choose the file.');
        }
      }
      if (moveOnly) {
        const at = moveCursorTo(info.point);
        return Object.assign({ ok: true, action, phase: 'move', target: desc, point: at }, meta());
      }
      if (action === 'hover') {
        moveCursorTo(info.point);
        target = target || document.body;
        const at = { clientX: info.point.x, clientY: info.point.y };
        target.dispatchEvent(makePointer(target, 'pointerover', at));
        target.dispatchEvent(makeMouse(target, 'mouseover', at));
        target.dispatchEvent(makeMouse(target, 'mouseenter', Object.assign({ bubbles: false }, at)));
        target.dispatchEvent(makeMouse(target, 'mousemove', at));
        return Object.assign({ ok: true, action, target: desc, point: info.point }, meta());
      }
      clickCursorAt(info.point);
      const requestedButton = String(opts.button || '').toLowerCase();
      const buttonName = ['left', 'right', 'middle'].includes(requestedButton) ? requestedButton : 'left';
      const rawCount = opts.click_count != null ? opts.click_count : opts.clickCount;
      const count = Math.max(1, Math.min(3, Math.floor(Number(rawCount) || 1)));
      clickSequence(target || document.body, info.point, buttonName, count);
      return Object.assign({
        ok: true,
        action,
        button: buttonName,
        click_count: count,
        target: desc,
        point: info.point,
      }, meta());
    }
    if (action === 'focus') {
      target = resolve(opts, false);
      desc = describeTarget(target);
      scrollIntoView(target);
      focusElement(target);
      return Object.assign({ ok: true, action, target: desc }, meta());
    }
    if (action === 'type' || action === 'fill' || action === 'clear') {
      target = resolve(opts, true);
      desc = describeTarget(target);
      scrollIntoView(target);
      focusElement(target);
      const value = action === 'clear' ? '' : (opts.value == null ? '' : String(opts.value));
      if (action === 'type' && opts.clear === true) {
        writeValue(target, '', 'fill');
      }
      const written = action === 'type' ? typeText(target, value)
        : action === 'fill' ? writeValue(target, value, 'fill')
        : writeValue(target, '', 'fill');
      return Object.assign({ ok: true, action, target: desc, value: written }, meta());
    }
    if (action === 'select') {
      target = resolve(opts, false);
      desc = describeTarget(target);
      if (target.tagName !== 'SELECT') {
        throw new Error('That is not a native <select>. Click it, then snapshot and click the option you want.');
      }
      scrollIntoView(target);
      focusElement(target);
      const chosen = selectOptions(target, opts);
      return Object.assign({ ok: true, action, target: desc, value: chosen.values, labels: chosen.labels }, meta());
    }
    if (action === 'check' || action === 'uncheck') {
      target = resolve(opts, false);
      desc = describeTarget(target);
      if (target.disabled || target.getAttribute('aria-disabled') === 'true') throw new Error('That element is disabled.');
      const want = action === 'check';
      const now = checkedOf(target);
      if (now === null) throw new Error('That element is not a checkbox, radio or switch.');
      scrollIntoView(target);
      const point = centerOf(target);
      if (moveOnly) {
        const at = moveCursorTo(point);
        return Object.assign({ ok: true, action, phase: 'move', target: desc, point: at }, meta());
      }
      clickCursorAt(point);
      if (now !== want) {
        if ('checked' in target && typeof target.checked === 'boolean') {
          if (!want && target.type === 'radio') {
            setNativeChecked(target, false);
            fireChange(target);
          } else {
            target.click();
          }
        } else {
          target.click();
        }
      }
      return Object.assign({ ok: true, action, target: desc, checked: checkedOf(target) }, meta());
    }
    if (action === 'drag') {
      const source = resolveSpec(opts.source);
      const destination = resolveSpec(opts.target);
      scrollIntoView(source);
      const sourcePoint = centerOf(source);
      scrollIntoView(destination);
      const destinationPoint = centerOf(destination);
      const sourceDesc = describeTarget(source);
      const targetDesc = describeTarget(destination);
      if (moveOnly) {
        const at = moveCursorTo(sourcePoint);
        return Object.assign({
          ok: true,
          action,
          phase: 'move',
          source: sourceDesc,
          target: targetDesc,
          point: at,
          end_point: destinationPoint,
        }, meta());
      }
      if (phase === 'down') {
        moveCursorTo(sourcePoint);
        startDrag(source, destination, sourcePoint);
        moveCursorTo(destinationPoint);
        return Object.assign({
          ok: true,
          action,
          phase: 'down',
          source: sourceDesc,
          target: targetDesc,
          point: destinationPoint,
        }, meta());
      }
      if (phase === 'up') {
        moveCursorTo(destinationPoint);
        finishDrag();
        return Object.assign({
          ok: true,
          action,
          phase: 'up',
          source: sourceDesc,
          target: targetDesc,
          point: destinationPoint,
        }, meta());
      }
      moveCursorTo(sourcePoint);
      startDrag(source, destination, sourcePoint);
      moveCursorTo(destinationPoint);
      finishDrag();
      return Object.assign({ ok: true, action, source: sourceDesc, target: targetDesc, point: destinationPoint }, meta());
    }
    if (action === 'press') {
      target = hasElementTarget(opts)
        ? resolve(opts, false)
        : (document.activeElement || document.body);
      desc = target === document.body ? null : describeTarget(target);
      const key = String(opts.key || '');
      if (!key) throw new Error('Press needs a key, such as Enter, Escape, Tab or a single character.');
      if (target !== document.body && target !== document.documentElement) focusElement(target);
      const mods = new Set(Array.isArray(opts.modifiers) ? opts.modifiers.map((m) => String(m).toLowerCase()) : []);
      const ctrlKey = mods.has('ctrl') || mods.has('control') || opts.ctrl === true;
      const shiftKey = mods.has('shift') || opts.shift === true;
      const altKey = mods.has('alt') || opts.alt === true;
      const metaKey = mods.has('meta') || mods.has('cmd') || mods.has('command') || opts.meta === true;
      const keys = { ctrlKey, shiftKey, altKey, metaKey };
      const down = keyboardEvent(target, 'keydown', key, keys);
      const allowed = target.dispatchEvent(down);
      if (allowed && !down.defaultPrevented) {
        if (key === 'Enter' || key === ' ') {
          if (target.tagName === 'A' || target.tagName === 'BUTTON' || target.tagName === 'SUMMARY') {
            target.click();
          } else if (key === ' ' && (target.tagName === 'INPUT' || target.getAttribute('role') === 'checkbox' || target.getAttribute('role') === 'switch')) {
            target.click();
          } else if (key === 'Enter' && target.tagName === 'INPUT' && target.form) {
            if (typeof target.form.requestSubmit === 'function') target.form.requestSubmit();
            else target.form.submit();
          }
        } else if (key === 'Tab') {
          moveFocus(target, shiftKey);
        }
      }
      if (key.length === 1 || key === 'Enter') {
        target.dispatchEvent(keyboardEvent(target, 'keypress', key, keys));
      }
      target.dispatchEvent(keyboardEvent(target, 'keyup', key, keys));
      return Object.assign({ ok: true, action, target: desc, key }, meta());
    }
    if (action === 'submit') {
      target = resolve(opts, true);
      desc = describeTarget(target);
      const form = target.tagName === 'FORM' ? target : (target.closest ? target.closest('form') : null);
      if (!form) throw new Error('That element is not inside a form.');
      if (typeof form.requestSubmit === 'function') form.requestSubmit();
      else form.submit();
      return Object.assign({ ok: true, action, target: desc }, meta());
    }
    if (action === 'scroll') {
      const controlled = opts.direction != null || opts.amount != null || opts.x != null || opts.y != null || opts.delta_x != null || opts.delta_y != null;
      if (hasElementTarget(opts)) {
        target = resolve(opts, false);
        desc = describeTarget(target);
      }
      const amount = Number(opts.amount) || 600;
      const direction = String(opts.direction || '').toLowerCase();
      if (!controlled) {
        if (!target) throw new Error('Scroll needs a target, a direction, or scroll coordinates.');
        scrollIntoView(target);
        return Object.assign({ ok: true, action, target: desc }, meta());
      }
      const hasDelta = opts.delta_x != null || opts.delta_y != null;
      let dx = Number(opts.delta_x) || 0;
      let dy = Number(opts.delta_y) || 0;
      if (!hasDelta) {
        if (direction === 'up') dy = -amount;
        else if (direction === 'down') dy = amount;
        else if (direction === 'left') dx = -amount;
        else if (direction === 'right') dx = amount;
      }
      if (direction === 'top') {
        if (target) target.scrollTop = 0;
        else window.scrollTo(window.scrollX || 0, 0);
      } else if (direction === 'bottom') {
        if (target) target.scrollTop = target.scrollHeight;
        else window.scrollTo(window.scrollX || 0, scrollState().maxY);
      } else if (opts.x != null || opts.y != null) {
        if (target) {
          target.scrollLeft = Number(opts.x) || 0;
          target.scrollTop = Number(opts.y) || 0;
        } else {
          window.scrollTo(Number(opts.x) || 0, Number(opts.y) || 0);
        }
      } else if (target) {
        try {
          target.scrollBy({ left: dx, top: dy, behavior: 'instant' });
        } catch {
          target.scrollLeft += dx;
          target.scrollTop += dy;
        }
      } else if (dx !== 0 || dy !== 0) {
        window.scrollBy(dx, dy);
      } else {
        window.scrollBy(0, amount);
      }
      const out = Object.assign({ ok: true, action, target: desc }, meta());
      if (target) out.target_scroll = { x: Math.round(target.scrollLeft || 0), y: Math.round(target.scrollTop || 0) };
      return out;
    }
    throw new Error('Unknown action "' + action + '". Use click, focus, hover, type, fill, clear, select, check, uncheck, drag, press, submit or scroll.');
  };

  const check = (opts) => {
    opts = optionsWithLocator(opts || {});
    const gone = opts.gone === true;
    const caseSensitive = opts.case_sensitive === true;
    const tests = [];
    if (opts.ref != null && String(opts.ref) !== '') {
      const held = refs.get(String(opts.ref));
      const found = !!(held && held.isConnected);
      tests.push({ kind: 'ref', ok: gone ? !found : found, value: String(opts.ref) });
    }
    if (opts.selector != null && String(opts.selector) !== '') {
      let found = false;
      try {
        found = !!document.querySelector(String(opts.selector));
      } catch (error) {
        throw new Error('Invalid CSS selector: ' + error.message);
      }
      tests.push({ kind: 'selector', ok: gone ? !found : found, value: String(opts.selector) });
    }
    if (opts.text != null && String(opts.text) !== '') {
      const hay = pageSquashedText(200000);
      const needle = String(opts.text);
      const found = caseSensitive ? hay.includes(needle) : hay.toLowerCase().includes(needle.toLowerCase());
      tests.push({ kind: 'text', ok: gone ? !found : found, value: clip(needle, 200) });
    }
    if (opts.url != null && String(opts.url) !== '') {
      const needle = String(opts.url);
      const found = caseSensitive ? location.href.includes(needle) : location.href.toLowerCase().includes(needle.toLowerCase());
      tests.push({ kind: 'url', ok: gone ? !found : found, value: clip(needle, 300) });
    }
    if (opts.ready_state != null && opts.ready_state !== false) {
      const want = opts.ready_state === true ? 'complete' : String(opts.ready_state);
      tests.push({ kind: 'ready_state', ok: document.readyState === want, value: want });
    }
    if (!tests.length) throw new Error('Wait needs selector, text, url or ready_state.');
    const matched = tests.every((t) => t.ok);
    return {
      matched,
      checks: tests,
      url: location.href,
      title: document.title,
      readyState: document.readyState,
      scroll: scrollState(),
      controller: cursorController(),
    };
  };

  const api = Object.freeze({ version: VERSION, meta, snapshot, act, check, setTheme: setCursorTheme });
  try {
    Object.defineProperty(window, '__zeronBrowserAgent', {
      value: api,
      configurable: true,
      writable: false,
      enumerable: false,
    });
  } catch {
    window.__zeronBrowserAgent = api;
  }
  installDiagnostics();
  return VERSION;
})();
]==]
