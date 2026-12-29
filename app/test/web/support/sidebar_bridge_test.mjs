// Runs the real injected script with deterministic DOM mutation delivery.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const source = readFileSync(new URL('../../../assets/web/dsh_web_sidebar.js', import.meta.url), 'utf8');

function page({ mounted = true, collapsed = true, layout = '', clone = true, userAgent = '', abort = true } = {}) {
  const observers = [];
  const messages = [];
  function element(parent, attrs = {}) {
    return { parent, attrs, hasAttribute(name) { return name in this.attrs; },
      getAttribute(name) { return this.attrs[name] ?? null; } };
  }
  const html = element(null, { 'data-dsh-app-layout': layout });
  let root = mounted ? element(html) : null;
  function frame(parent, folded) {
    return element(parent, { 'data-sidebar-drawer': 'true',
      ...(folded ? { 'data-sidebar-collapsed': 'true' } : {}) });
  }
  let current = root ? frame(root, collapsed) : null;
  let boot = null;
  const app = { textContent: '' };
  let delayed;
  const document = { documentElement: html, getElementById(id) {
    assert.equal(id, 'root');
    return app;
  }, querySelector(selector) {
    if (selector === '[data-dsh-boot]') return boot;
    if (selector === '[data-slot="root"]') return root;
    assert.equal(selector, '[data-slot="root"] > [class*="_frame"]');
    return current;
  } };
  class MutationObserver {
    constructor(callback) { this.callback = callback; observers.push(this); }
    observe(target, options) { this.target = target; this.options = options; }
    disconnect() { this.target = null; }
  }
  function mutate(target, type, name) {
    const pending = observers.filter(o => {
      let node = target;
      while (node && node !== o.target) node = o.options?.subtree ? node.parent : null;
      return node && o.options[type] &&
        (type !== 'attributes' || !o.options.attributeFilter || o.options.attributeFilter.includes(name));
    });
    pending.forEach(o => o.callback([{ target, type, attributeName: name }]));
  }
  function attr(target, name, present) {
    if (present) target.attrs[name] = 'true';
    else delete target.attrs[name];
    mutate(target, 'attributes', name);
  }
  const context = vm.createContext({ document, MutationObserver,
    window: { setTimeout(fn) { delayed = fn; }, navigator: { userAgent }, structuredClone: clone ? structuredClone : undefined,
      AbortSignal: abort ? AbortSignal : function AbortSignal() {},
      DshAppSidebar: { postMessage(value) { messages.push(value); } } } });
  const inject = () => vm.runInContext(source, context);
  inject();
  return { messages, inject, app, document,
    tick() { const fn = delayed; delayed = undefined; fn?.(); },
    boot(textContent) {
      boot = { textContent };
      mutate(html, 'childList');
    },
    toggle(folded) { attr(current, 'data-sidebar-collapsed', folded); },
    drawer(present) { attr(current, 'data-sidebar-drawer', present); },
    layout(value) {
      html.attrs['data-dsh-app-layout'] = value;
      mutate(html, 'attributes', 'data-dsh-app-layout');
    },
    mount(folded = true) {
      root = element(html);
      current = frame(root, folded);
      mutate(html, 'childList');
    },
    replaceFrame(folded = true) {
      const old = current;
      current = frame(root, folded);
      mutate(root, 'childList');
      assert.equal(observers.filter(o => o.target === old).length, 0);
    },
    remove() { root = null; current = null; mutate(html, 'childList'); },
    observerCount() { return observers.length; },
  };
}

test('mounted drawer reports open and closed, without duplicate messages', () => {
  const p = page();
  p.toggle(false);
  p.toggle(false);
  p.toggle(true);
  assert.deepEqual(p.messages, ['open', 'closed']);
});

test('root mounts after injection: opening still hides the marker', () => {
  const p = page({ mounted: false });
  p.mount();
  p.toggle(false);
  p.toggle(true);
  assert.deepEqual(p.messages, ['open', 'closed']);
});

test('an unmounted app on old Chromium gets one fixed notice without forwarding the user agent', () => {
  const userAgent = 'Mobile wv Chrome/78.0.3904.96 private-device';
  const old = page({ mounted: false, userAgent });
  old.inject();
  assert.deepEqual(old.messages, ['legacyWebView']);
  assert.deepEqual(page({ userAgent }).messages, []);
  assert.deepEqual(page({ mounted: false, userAgent: 'Chrome/80.0' }).messages, []);
  assert.deepEqual(page({ mounted: false, userAgent: 'Safari/603.1.30' }).messages, []);
});

test('one delayed warning for an empty mount point, without reporting page contents', () => {
  const p = page({ mounted: false, userAgent: 'Safari/604.1' });
  p.app.textContent = '  ';
  assert.deepEqual(p.messages, []);
  p.tick();
  p.inject();
  p.tick();
  assert.deepEqual(p.messages, ['emptyRoot']);
});

test('no empty-page warning if there is content, another diagnosis or a late mount', () => {
  for (const change of [
    p => p.mount(),
    p => { p.app.textContent = 'private error'; },
    p => { p.app.firstElementChild = {}; },
    p => { p.document.hidden = true; },
  ]) {
    const p = page({ mounted: false });
    change(p);
    p.tick();
    assert.deepEqual(p.messages, []);
  }
  const old = page({ mounted: false, userAgent: 'Chrome/59.0' });
  old.tick();
  assert.deepEqual(old.messages, ['legacyWebView']);
});

test('a newer Chromium shell still reports missing frontend APIs only after a failed boot', () => {
  const old = { mounted: false, userAgent: 'Mobile wv Chrome/87.0 private-device', abort: false };
  const slow = page(old);
  slow.mount();
  slow.tick();
  assert.deepEqual(slow.messages, []);
  const empty = page(old);
  assert.deepEqual(empty.messages, []);
  empty.tick();
  assert.deepEqual(empty.messages, ['legacyWebView']);
  const failed = page(old);
  failed.boot('Failed to load plugins: signal.throwIfAborted is not a function (private context)');
  failed.tick();
  assert.deepEqual(failed.messages, ['legacyWebView']);
  const modern = page({ ...old, abort: true });
  modern.boot('Failed to load plugins: signal.throwIfAborted is not a function');
  assert.deepEqual(modern.messages, []);
});

test('a boot notice is not followed by a second empty-page notice', () => {
  const p = page({ mounted: false, clone: false });
  p.boot('Failed to load plugins: structuredClone is not defined');
  p.tick();
  assert.deepEqual(p.messages, ['missingStructuredClone']);
});

test('only a missing browser API plus the matching boot failure triggers one fixed diagnostic', () => {
  const message = 'HARNESSFailed to load pluginsstructuredClone is not defined';
  const pageWithApi = page({ mounted: false });
  pageWithApi.boot(message);
  assert.deepEqual(pageWithApi.messages, []);
  const p = page({ mounted: false, clone: false });
  p.boot('HARNESSLoading plugins…');
  p.boot('HARNESSFailed to load pluginsunrelated error');
  assert.deepEqual(p.messages, []);
  p.boot(message + ' private details');
  p.boot(message);
  p.inject();
  assert.deepEqual(p.messages, ['missingStructuredClone']);
});

test('a plugin import failure reports a fixed signal only inside a failed boot', () => {
  const message = 'HARNESSFailed to load pluginsprivate-plug-in\nweb boot: 1 entry did not activate\n' +
    'private-plug-in: import failed (see console for the import error)';
  const p = page({ mounted: false });
  p.app.textContent = message;
  p.boot('HARNESSLoading plugins…');
  p.boot('HARNESSFailed to load pluginsunrelated error');
  assert.deepEqual(p.messages, []);
  p.boot(message);
  p.boot(message);
  p.inject();
  assert.deepEqual(p.messages, ['pluginImportFailed']);

  const mounted = page();
  mounted.boot(message);
  assert.deepEqual(mounted.messages, []);
});

test('late root can already contain an open drawer', () => {
  const p = page({ mounted: false });
  p.mount(false);
  assert.deepEqual(p.messages, ['open']);
});

test('root and frame replacements rebind, removal restores the marker', () => {
  const p = page({ collapsed: false });
  p.replaceFrame();
  p.toggle(false);
  p.remove();
  p.mount(false);
  p.toggle(true);
  assert.deepEqual(p.messages, ['open', 'closed', 'open', 'closed', 'open', 'closed']);
});

test('phone layout and wide columns do not hide the marker', () => {
  const p = page({ collapsed: false, layout: 'drawer' });
  assert.deepEqual(p.messages, []);
  p.layout('');
  p.drawer(false);
  p.drawer(true);
  p.layout('drawer');
  assert.deepEqual(p.messages, ['open', 'closed', 'open', 'closed']);
});

test('reinjection does not duplicate observers or reports', () => {
  const p = page();
  const count = p.observerCount();
  p.inject();
  assert.equal(p.observerCount(), count);
  p.toggle(false);
  assert.deepEqual(p.messages, ['open']);
});
