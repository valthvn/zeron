-- DOM helper injected into the real browser panel's page by the browser agent.
-- It stays synchronous: WebKitGTK's web:eval does not await JavaScript Promises.

return [==[
(() => {
  const VERSION = '1';
  const existing = window.__zeronBrowserAgent;
  if (existing && existing.version === VERSION) return VERSION;

  const refs = new Map();
  let seq = 0;
  const MAX_TEXT = 20000;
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
  const meta = () => ({
    url: location.href,
    title: document.title,
    readyState: document.readyState,
    viewport: { w: Math.round(window.innerWidth), h: Math.round(window.innerHeight) },
    scroll: scrollState(),
  });

  const snapshot = (opts) => {
    opts = opts || {};
    const maxNodes = Math.max(1, Math.min(800, Number(opts.max_nodes) || 250));
    const wantText = opts.include_text !== false;
    const textChars = Math.max(0, Math.min(MAX_TEXT, opts.text_chars == null ? 6000 : Number(opts.text_chars)));
    refs.clear();
    seq = 0;
    const nodes = [];
    let truncated = false;
    let visited = 0;
    const active = document.activeElement;

    const consider = (el, offset, frameUrl) => {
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
      const ref = 'e' + (++seq);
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
        consider(el, offset, frame);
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
    const out = meta();
    out.focused = focused;
    out.nodes = nodes;
    out.text = wantText ? pageText(textChars) : null;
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
  const resolve = (opts, allowActive) => {
    opts = opts || {};
    if (opts.ref != null && String(opts.ref) !== '') {
      const ref = String(opts.ref);
      const el = refs.get(ref);
      if (!el) throw new Error('Unknown ref "' + ref + '". Take a fresh browser_snapshot, because refs reset on every snapshot and navigation.');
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
    throw new Error('Provide ref, selector or text for the target element.');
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
    opts = opts || {};
    const action = String(opts.action || '').toLowerCase();
    let target = null;
    let desc = null;
    if (action === 'click') {
      target = resolve(opts, false);
      desc = describeTarget(target);
      if (target.disabled || target.getAttribute('aria-disabled') === 'true') throw new Error('That element is disabled.');
      const type = (target.getAttribute('type') || '').toLowerCase();
      if (target.tagName === 'INPUT' && type === 'file') {
        throw new Error('File inputs need the native file picker; ask the person to choose the file.');
      }
      scrollIntoView(target);
      const rect = target.getBoundingClientRect();
      const at = { clientX: rect.left + rect.width / 2, clientY: rect.top + rect.height / 2 };
      target.dispatchEvent(makePointer(target, 'pointerover', at));
      target.dispatchEvent(makeMouse(target, 'mouseover', at));
      target.dispatchEvent(makeMouse(target, 'mouseenter', Object.assign({ bubbles: false }, at)));
      target.dispatchEvent(makeMouse(target, 'mousemove', at));
      target.dispatchEvent(makePointer(target, 'pointerdown', Object.assign({ buttons: 1 }, at)));
      target.dispatchEvent(makeMouse(target, 'mousedown', Object.assign({ buttons: 1 }, at)));
      target.dispatchEvent(makePointer(target, 'pointerup', at));
      target.dispatchEvent(makeMouse(target, 'mouseup', at));
      if (typeof target.click === 'function') target.click();
      else target.dispatchEvent(makeMouse(target, 'click', at));
      return Object.assign({ ok: true, action, target: desc }, meta());
    }
    if (action === 'focus') {
      target = resolve(opts, false);
      desc = describeTarget(target);
      scrollIntoView(target);
      focusElement(target);
      return Object.assign({ ok: true, action, target: desc }, meta());
    }
    if (action === 'hover') {
      target = resolve(opts, false);
      desc = describeTarget(target);
      scrollIntoView(target);
      const rect = target.getBoundingClientRect();
      const at = { clientX: rect.left + rect.width / 2, clientY: rect.top + rect.height / 2 };
      target.dispatchEvent(makePointer(target, 'pointerover', at));
      target.dispatchEvent(makeMouse(target, 'mouseover', at));
      target.dispatchEvent(makeMouse(target, 'mouseenter', Object.assign({ bubbles: false }, at)));
      target.dispatchEvent(makeMouse(target, 'mousemove', at));
      return Object.assign({ ok: true, action, target: desc }, meta());
    }
    if (action === 'type' || action === 'fill' || action === 'clear') {
      target = resolve(opts, true);
      desc = describeTarget(target);
      scrollIntoView(target);
      focusElement(target);
      const value = action === 'clear' ? '' : (opts.value == null ? '' : String(opts.value));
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
    if (action === 'press') {
      target = (opts.ref != null || opts.selector != null || opts.text != null)
        ? resolve(opts, false)
        : (document.activeElement || document.body);
      desc = target === document.body ? null : describeTarget(target);
      const key = String(opts.key || '');
      if (!key) throw new Error('Press needs a key, such as Enter, Escape, Tab, Tab or a single character.');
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
      if (opts.ref != null || opts.selector != null || opts.text != null) {
        target = resolve(opts, false);
        desc = describeTarget(target);
      }
      const amount = Number(opts.amount) || 600;
      const direction = String(opts.direction || '').toLowerCase();
      if (!controlled) {
        if (!target) throw new Error('Scroll needs a target, a direction, or scroll coordinates.');
        scrollIntoView(target);
      } else if (direction === 'top') {
        window.scrollTo(0, 0);
      } else if (direction === 'bottom') {
        window.scrollTo(0, scrollState().maxY);
      } else if (direction === 'up') {
        window.scrollBy(0, -amount);
      } else if (direction === 'down') {
        window.scrollBy(0, amount);
      } else if (direction === 'left') {
        window.scrollBy(-amount, 0);
      } else if (direction === 'right') {
        window.scrollBy(amount, 0);
      } else if (opts.x != null || opts.y != null) {
        window.scrollTo(Number(opts.x) || 0, Number(opts.y) || 0);
      } else if (opts.delta_x != null || opts.delta_y != null) {
        window.scrollBy(Number(opts.delta_x) || 0, Number(opts.delta_y) || 0);
      } else {
        window.scrollBy(0, amount);
      }
      return Object.assign({ ok: true, action, target: desc }, meta());
    }
    throw new Error('Unknown action "' + action + '". Use click, focus, hover, type, fill, clear, select, check, uncheck, press, submit or scroll.');
  };

  const check = (opts) => {
    opts = opts || {};
    const gone = opts.gone === true;
    const caseSensitive = opts.case_sensitive === true;
    const tests = [];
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
    };
  };

  const api = Object.freeze({ version: VERSION, meta, snapshot, act, check });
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
  return VERSION;
})();
]==]
