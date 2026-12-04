import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { mkdtemp, readFile, rm, writeFile, mkdir } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { extname, join, normalize, resolve } from 'node:path';

const root = resolve(import.meta.dirname, '..');
const evidence = resolve(import.meta.dirname, '../../.superpowers/sdd/auradsp-promo/evidence');
const profile = await mkdtemp(join(tmpdir(), 'auradsp-app-browser-'));
const edge = 'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe';
const mime = {
  '.html': 'text/html; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.woff2': 'font/woff2',
};

const server = createServer(async (request, response) => {
  try {
    const pathname = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
    const file = normalize(join(root, pathname === '/' ? 'index.html' : pathname));
    if (!file.startsWith(root)) {
      response.writeHead(403).end();
      return;
    }
    const body = await readFile(file);
    response.writeHead(200, { 'content-type': mime[extname(file)] || 'application/octet-stream' });
    response.end(body);
  } catch {
    response.writeHead(404).end();
  }
});

await new Promise((resolveListen) => server.listen(0, '127.0.0.1', resolveListen));
const port = server.address().port;
const browser = spawn(edge, [
  '--headless=new',
  '--no-first-run',
  '--no-default-browser-check',
  '--disable-extensions',
  '--disable-background-networking',
  '--disable-component-update',
  '--disable-default-apps',
  '--no-pings',
  '--use-gl=angle',
  '--use-angle=swiftshader',
  '--enable-unsafe-swiftshader',
  `--user-data-dir=${profile}`,
  '--remote-debugging-port=9333',
  'about:blank',
], { stdio: ['ignore', 'ignore', 'pipe'] });
let browserErrors = '';
browser.stderr.on('data', (chunk) => { browserErrors += chunk.toString(); });

async function waitForEndpoint() {
  const deadline = Date.now() + 20000;
  while (Date.now() < deadline) {
    try {
      const response = await fetch('http://127.0.0.1:9333/json/list');
      const pages = await response.json();
      const page = pages.find((entry) => entry.type === 'page');
      if (page?.webSocketDebuggerUrl) return page.webSocketDebuggerUrl;
    } catch {}
    await new Promise((resolveWait) => setTimeout(resolveWait, 100));
  }
  throw new Error(`Edge DevTools endpoint did not start: ${browserErrors}`);
}

const socket = new WebSocket(await waitForEndpoint());
await new Promise((resolveOpen, reject) => {
  socket.addEventListener('open', resolveOpen, { once: true });
  socket.addEventListener('error', reject, { once: true });
});
let nextId = 0;
const pending = new Map();
const events = [];
const requests = [];
socket.addEventListener('message', (message) => {
  const payload = JSON.parse(message.data);
  if (payload.id) {
    const waiter = pending.get(payload.id);
    if (!waiter) return;
    pending.delete(payload.id);
    if (payload.error) waiter.reject(new Error(JSON.stringify(payload.error)));
    else waiter.resolve(payload.result);
    return;
  }
  if (payload.method === 'Network.requestWillBeSent') requests.push(payload.params.request.url);
  events.push(payload);
});

function send(method, params = {}) {
  const id = ++nextId;
  return new Promise((resolveSend, reject) => {
    pending.set(id, { resolve: resolveSend, reject });
    socket.send(JSON.stringify({ id, method, params }));
  });
}

async function evaluate(expression) {
  const result = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
  if (result.exceptionDetails) {
    throw new Error(result.exceptionDetails.exception?.description || result.exceptionDetails.text);
  }
  return result.result.value;
}

async function wait(expression, timeout = 15000) {
  return evaluate(`new Promise((resolve, reject) => {
    const started = performance.now();
    const check = () => {
      if (${expression}) return resolve(true);
      if (performance.now() - started > ${timeout}) return reject(new Error('Timed out: ' + ${JSON.stringify(expression)}));
      setTimeout(check, 40);
    };
    check();
  })`);
}

async function click(selector) {
  const point = await evaluate(`(() => {
    const el = document.querySelector(${JSON.stringify(selector)});
    if (!el) throw new Error('Missing ' + ${JSON.stringify(selector)});
    const r = el.getBoundingClientRect();
    const x = r.x + r.width / 2, y = r.y + r.height / 2;
    if (!el.contains(document.elementFromPoint(x, y))) throw new Error('Covered ' + ${JSON.stringify(selector)});
    return { x, y };
  })()`);
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: point.x, y: point.y });
  await send('Input.dispatchMouseEvent', { type: 'mousePressed', x: point.x, y: point.y, button: 'left', clickCount: 1 });
  await send('Input.dispatchMouseEvent', { type: 'mouseReleased', x: point.x, y: point.y, button: 'left', clickCount: 1 });
}

async function jump(index) {
  await click(`#chapter-rail [data-jump="${index}"]`);
  await wait(`document.body.dataset.chapter === '${index + 1}'`);
  await wait(`Number(document.querySelector('#product-canvas').dataset.chapter) === ${index + 1}`);
}

async function screenshot(name) {
  await mkdir(evidence, { recursive: true });
  const shot = await send('Page.captureScreenshot', { format: 'png' });
  await writeFile(join(evidence, name), Buffer.from(shot.data, 'base64'));
}

const failures = [];
const passed = [];
function pass(label) { passed.push(label); console.log(`PASS ${label}`); }

try {
  await send('Page.enable');
  await send('Runtime.enable');
  await send('Log.enable');
  await send('Network.enable');
  await send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-reduced-motion', value: 'no-preference' }] });
  await send('Emulation.setDeviceMetricsOverride', { width: 1440, height: 900, deviceScaleFactor: 1, mobile: false });
  await send('Page.navigate', { url: `http://127.0.0.1:${port}/` });
  await wait(`Boolean(window.__AURA_SITE__?.renderer?.ready)`);
  await wait(`document.querySelectorAll('#chapter-rail .chapter-point').length === 10`);
  assert.equal(await evaluate(`document.body.dataset.chapter`), '1');
  assert.equal(await evaluate(`document.querySelector('#product-stage').dataset.renderer`), 'webgl');
  pass('homepage boots real WebGL and renders ten data-driven chapters');

  await jump(4);
  await evaluate(`new Promise(resolve => setTimeout(resolve, 1400))`);
  assert.equal(await evaluate(`location.hash`), '#chapter-05');
  assert.match(await evaluate(`document.querySelector('#chapter-title').textContent`), /频响、卷积/);
  assert.equal(await evaluate(`document.querySelector('#product-canvas').dataset.view`), 'processing');
  await click('[data-spot="eq"]');
  await wait(`document.querySelector('[data-spot="eq"]').getAttribute('aria-pressed') === 'true'`);
  await wait(`document.querySelector('#inspection-note').hidden === false`);
  assert.equal(await evaluate(`document.querySelector('[data-spot="eq"]').getAttribute('aria-pressed')`), 'true');
  assert.match(await evaluate(`document.querySelector('#announcer').textContent`), /第 05 章/);
  pass('chapter navigation updates hash, copy, camera, inspection hotspots and live announcement');

  await wait(`Boolean(document.querySelector('[data-action="flow"]'))`);
  await click('[data-action="flow"]');
  const pausedPhase = await evaluate(`document.querySelector('#product-canvas').dataset.signalPhase`);
  await evaluate(`new Promise(resolve => setTimeout(resolve, 250))`);
  assert.equal(await evaluate(`document.querySelector('#product-canvas').dataset.signalPhase`), pausedPhase);
  await click('[data-action="flow"]');
  await wait(`document.querySelector('#product-canvas').dataset.signalPhase !== '${pausedPhase}'`);
  pass('every WebGL chapter can pause and resume the automatic signal phase');

  await evaluate(`document.querySelector('.skip-link').click()`);
  await wait(`document.activeElement?.id === 'chapter-controls'`);
  assert.equal(await evaluate(`window.__AURA_SITE__.state.index`), 4);
  assert.equal(await evaluate(`location.hash`), '#chapter-05');
  pass('skip link focuses controls without changing the current chapter');

  await evaluate(`document.querySelector('[data-spot="eq"]').focus()`);
  await evaluate(`window.__AURA_SITE__.jump(5)`);
  await wait(`document.body.dataset.chapter === '6'`);
  assert.equal(await evaluate(`document.activeElement?.id`), 'chapter-controls');
  await evaluate(`window.__AURA_SITE__.jump(4)`);
  await wait(`document.body.dataset.chapter === '5'`);
  pass('chapter changes move hotspot focus to the next logical control group');

  await evaluate(`document.querySelector('[data-action="zoom-in"]').focus()`);
  await evaluate(`window.__AURA_SITE__.jump(5)`);
  await wait(`document.body.dataset.chapter === '6'`);
  assert.equal(await evaluate(`document.activeElement?.dataset.action`), 'zoom-in');
  await evaluate(`document.querySelector('[data-action="focus"]').focus()`);
  await evaluate(`window.__AURA_SITE__.jump(6)`);
  await wait(`document.body.dataset.chapter === '7'`);
  assert.equal(await evaluate(`document.activeElement?.id`), 'chapter-controls');
  pass('chapter changes preserve matching control focus or return focus to the control group');

  await jump(0);
  await click('[data-action="inside"]');
  await wait(`Number(document.querySelector('#product-canvas').dataset.explosion) > 0.8`);
  assert.equal(await evaluate(`window.__AURA_SITE__.state.explosion`), 100);
  pass('inside control explodes the procedural rack');

  assert.equal(await evaluate(`document.querySelector('[data-action="inside"]').getAttribute('aria-label')`), '内部视图');
  await click('[data-action="inside"]');
  assert.equal(await evaluate(`document.querySelector('[data-action="inside"]').getAttribute('aria-label')`), '内部视图');
  assert.equal(await evaluate(`document.querySelector('[data-action="inside"]').getAttribute('aria-pressed')`), 'false');
  await click('[data-action="inside"]');
  assert.equal(await evaluate(`document.querySelector('[data-action="inside"]').getAttribute('aria-pressed')`), 'true');
  await click('[data-action="inside"]');
  assert.equal(await evaluate(`document.querySelector('[data-action="inside"]').getAttribute('aria-pressed')`), 'false');
  assert.equal(await evaluate(`document.querySelector('[data-action="flow"]').getAttribute('aria-label')`), '信号流动');
  await click('[data-action="flow"]');
  assert.equal(await evaluate(`document.querySelector('[data-action="flow"]').getAttribute('aria-label')`), '信号流动');
  assert.equal(await evaluate(`document.querySelector('[data-action="flow"]').getAttribute('aria-pressed')`), 'false');
  await click('[data-action="flow"]');
  pass('toggle controls keep stable accessible names while exposing pressed state');
  await wait(`Math.abs(Number(document.querySelector('#product-canvas').dataset.explosion)) < 0.02`);
  await evaluate(`new Promise(resolve => setTimeout(resolve, 500))`);

  const surface = await evaluate(`(() => {
    const element = document.querySelector('#drag-surface');
    const r = element.getBoundingClientRect();
    for (let row = 1; row <= 5; row++) {
      for (let column = 1; column <= 5; column++) {
        const x = r.left + r.width * column / 6;
        const y = r.top + r.height * row / 6;
        if (document.elementFromPoint(x, y) === element) return { x, y };
      }
    }
    return null;
  })()`);
  assert.ok(surface);
  const orbitBeforePointer = await evaluate(`window.__AURA_SITE__.renderer.orbit.x`);
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: surface.x, y: surface.y });
  await send('Input.dispatchMouseEvent', { type: 'mousePressed', x: surface.x, y: surface.y, button: 'left', clickCount: 1 });
  for (let x = surface.x + 20; x <= surface.x + 140; x += 20) {
    await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y: surface.y, buttons: 1 });
  }
  await send('Input.dispatchMouseEvent', { type: 'mouseReleased', x: surface.x + 140, y: surface.y, button: 'left', clickCount: 1 });
  const orbitAfterPointer = await evaluate(`window.__AURA_SITE__.renderer.orbit.x`);
  assert.equal(Math.abs(orbitAfterPointer - orbitBeforePointer) > 0.1, true, JSON.stringify({ surface, orbitBeforePointer, orbitAfterPointer }));
  await wait(`Math.abs(Number(document.querySelector('#product-canvas').dataset.orbit.split(',')[0])) > 0.1`);
  await click('[data-action="zoom-in"]');
  await wait(`Number(document.querySelector('#product-canvas').dataset.zoom) < 0.95`);
  await click('[data-action="reset-view"]');
  await wait(`Math.abs(Number(document.querySelector('#product-canvas').dataset.orbit.split(',')[0])) < 0.02 && Math.abs(Number(document.querySelector('#product-canvas').dataset.zoom) - 1) < 0.02`);
  pass('pointer orbit, accessible zoom and reset change real camera state');

  const keyboard = await evaluate(`(() => {
    const surface = document.querySelector('#drag-surface');
    const renderer = window.__AURA_SITE__.renderer;
    const orbitBefore = renderer.orbit.x;
    const zoomBefore = renderer.targetZoom;
    surface.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true }));
    surface.dispatchEvent(new KeyboardEvent('keydown', { key: '+', bubbles: true }));
    const orbitAfter = renderer.orbit.x;
    const zoomAfter = renderer.targetZoom;
    surface.dispatchEvent(new KeyboardEvent('keydown', { key: '0', bubbles: true }));
    return { orbitBefore, orbitAfter, zoomBefore, zoomAfter, resetOrbit: renderer.orbit.x, resetZoom: renderer.targetZoom };
  })()`);
  assert.equal(Math.abs(keyboard.orbitAfter - keyboard.orbitBefore) > 0.01, true, JSON.stringify(keyboard));
  assert.equal(keyboard.zoomAfter < keyboard.zoomBefore, true, JSON.stringify(keyboard));
  assert.equal(keyboard.resetOrbit, 0);
  assert.equal(keyboard.resetZoom, 1);
  pass('keyboard orbit, zoom and reset control the real camera');

  assert.equal(await evaluate(`(() => { const event = new WheelEvent('wheel', { ctrlKey: true, deltaY: -120, cancelable: true, bubbles: true }); document.querySelector('#drag-surface').dispatchEvent(event); return event.defaultPrevented; })()`), false);
  pass('Ctrl wheel remains available for browser zoom');

  const beforeStory = await evaluate('scrollY');
  await click('#presentation');
  await wait(`scrollY > ${beforeStory + 30}`);
  await click('#presentation');
  assert.equal( await evaluate(`document.querySelector('#presentation').getAttribute('aria-pressed')`), 'false');
  pass('story playback advances and pauses on user input');

  await screenshot('app-desktop-overview.png');
  await jump(4);
  await screenshot('app-desktop-processing.png');

  await send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  await send('Emulation.setTouchEmulationEnabled', { enabled: true });
  await jump(0);
  await evaluate(`new Promise(resolve => setTimeout(resolve, 900))`);
  assert.equal(await evaluate(`document.documentElement.scrollWidth <= innerWidth`), true);
  const controlsFit = await evaluate(`(() => { const c = document.querySelector('#chapter-controls').getBoundingClientRect(); const f = document.querySelector('.story-footer').getBoundingClientRect(); return c.left >= 0 && c.right <= innerWidth && c.bottom <= f.top + 1; })()`);
  assert.equal(controlsFit, true);
  const touch = await evaluate(`(() => {
    const surface = document.querySelector('#drag-surface');
    const r = surface.getBoundingClientRect();
    for (let row = 1; row <= 5; row++) {
      for (let column = 1; column <= 5; column++) {
        const x = r.left + r.width * column / 6;
        const y = r.top + r.height * row / 6;
        if (document.elementFromPoint(x, y) === surface) return { x, y };
      }
    }
    return null;
  })()`);
  assert.ok(touch);
  await send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: touch.x, y: touch.y, id: 1 }] });
  for (let x = touch.x + 20; x <= touch.x + 120; x += 20) {
    await send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x, y: touch.y, id: 1 }] });
  }
  await send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  await wait(`Math.abs(Number(document.querySelector('#product-canvas').dataset.orbit.split(',')[0])) > 0.05`);
  await screenshot('app-mobile-overview.png');
  pass('mobile layout fits and real touch orbit works without horizontal overflow');

  await send('Emulation.setDeviceMetricsOverride', { width: 320, height: 568, deviceScaleFactor: 1, mobile: true });
  await jump(0);
  await evaluate(`new Promise(resolve => setTimeout(resolve, 900))`);
  await screenshot('app-small-phone-top.png');
  await evaluate(`document.querySelector('.story-copy').scrollTop = document.querySelector('.story-copy').scrollHeight`);
  const smallPhone = await evaluate(`(() => { const rect = (selector) => { const r = document.querySelector(selector).getBoundingClientRect(); return { top: r.top, bottom: r.bottom, left: r.left, right: r.right }; }; return { header: rect('.header'), copy: rect('.story-copy'), controls: rect('#chapter-controls'), footer: rect('.story-footer'), scrollWidth: document.documentElement.scrollWidth, width: innerWidth }; })()`);
  assert.equal(smallPhone.scrollWidth <= smallPhone.width + 1, true, JSON.stringify(smallPhone));
  assert.equal(smallPhone.copy.top >= smallPhone.header.bottom - 1, true, JSON.stringify(smallPhone));
  assert.equal(smallPhone.copy.bottom <= smallPhone.footer.top + 1, true, JSON.stringify(smallPhone));
  assert.equal(smallPhone.controls.bottom <= smallPhone.copy.bottom + 1, true, JSON.stringify(smallPhone));
  const smallPhoneTouch = await evaluate(`(() => {
    const surface = document.querySelector('#drag-surface');
    const r = surface.getBoundingClientRect();
    let point = null;
    const hits = [];
    for (let row = 1; row <= 5 && !point; row++) {
      for (let column = 1; column <= 5; column++) {
        const x = r.left + r.width * column / 6;
        const y = r.top + r.height * row / 6;
        const hit = document.elementFromPoint(x, y);
        hits.push({ x, y, tag: hit?.tagName, id: hit?.id, className: hit?.className });
        if (hit === surface) { point = { x, y }; break; }
      }
    }
    return { point, hits, orbitBefore: window.__AURA_SITE__.renderer.orbit.x };
  })()`);
  assert.ok(smallPhoneTouch.point, JSON.stringify(smallPhoneTouch));
  await send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: smallPhoneTouch.point.x, y: smallPhoneTouch.point.y, id: 1 }] });
  for (let step = 1; step <= 3; step++) {
    await send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x: smallPhoneTouch.point.x + step * 20, y: smallPhoneTouch.point.y, id: 1 }] });
  }
  await send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  await wait(`Math.abs(window.__AURA_SITE__.renderer.orbit.x - ${smallPhoneTouch.orbitBefore}) > 0.01`);
  pass('320px phone keeps a real touch-orbit hit area outside the narrative controls');
  await screenshot('app-small-phone-overview.png');
  pass('320px phone keeps controls inside the scrollable narrative without overflow');
  await send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  await evaluate(`new Promise(resolve => setTimeout(resolve, 200))`);

  const pinch = await evaluate(`(() => {
    const surface = document.querySelector('#drag-surface');
    const renderer = window.__AURA_SITE__.renderer;
    const rect = surface.getBoundingClientRect();
    const y = rect.y + rect.height * 0.5;
    const center = rect.x + rect.width * 0.5;
    const originalSet = surface.setPointerCapture;
    const originalRelease = surface.releasePointerCapture;
    const originalHas = surface.hasPointerCapture;
    surface.setPointerCapture = () => {};
    surface.releasePointerCapture = () => {};
    surface.hasPointerCapture = () => false;
    const fire = (type, id, x) => surface.dispatchEvent(new PointerEvent(type, { pointerId: id, pointerType: 'touch', clientX: x, clientY: y, button: 0, buttons: 1, bubbles: true }));
    const zoomBefore = renderer.targetZoom;
    const orbitBefore = renderer.orbit.x;
    fire('pointerdown', 1, center - 30);
    fire('pointerdown', 2, center + 30);
    fire('pointermove', 1, center - 70);
    fire('pointermove', 2, center + 70);
    fire('pointerup', 2, center + 70);
    fire('pointermove', 1, center - 30);
    fire('pointerup', 1, center - 30);
    surface.setPointerCapture = originalSet;
    surface.releasePointerCapture = originalRelease;
    surface.hasPointerCapture = originalHas;
    return { zoomBefore, zoomAfter: renderer.targetZoom, orbitBefore, orbitAfter: renderer.orbit.x };
  })()`);
  assert.equal(pinch.zoomAfter < pinch.zoomBefore, true, JSON.stringify(pinch));
  assert.equal(Math.abs(pinch.orbitAfter - pinch.orbitBefore) > 0.01, true, JSON.stringify(pinch));
  pass('pinch zoom keeps the remaining pointer active for orbit');

  await click('#presentation');
  await wait(`window.__AURA_SITE__.state.playing`);
  const presentationPoint = await evaluate(`(() => { const r = document.querySelector('#presentation').getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: presentationPoint.x, y: presentationPoint.y, id: 1 }] });
  await send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  await wait(`!window.__AURA_SITE__.state.playing`);
  const pausedScroll = await evaluate('scrollY');
  await evaluate(`new Promise(resolve => setTimeout(resolve, 250))`);
  assert.equal(await evaluate('scrollY'), pausedScroll);
  pass('touch pause stops story playback instead of restarting it');

  await send('Emulation.setDeviceMetricsOverride', { width: 568, height: 320, deviceScaleFactor: 1, mobile: true });
  await evaluate(`new Promise(resolve => setTimeout(resolve, 200))`);
  await jump(0);
  await evaluate(`new Promise(resolve => setTimeout(resolve, 900))`);
  await evaluate(`document.querySelector('.story-copy').scrollTop = document.querySelector('.story-copy').scrollHeight`);
  const shortLandscape = await evaluate(`(() => { const rect = (selector) => { const r = document.querySelector(selector).getBoundingClientRect(); return { top: r.top, bottom: r.bottom, left: r.left, right: r.right }; }; return { header: rect('.header'), copy: rect('.story-copy'), controls: rect('#chapter-controls'), footer: rect('.story-footer'), scrollWidth: document.documentElement.scrollWidth, width: innerWidth }; })()`);
  assert.equal(shortLandscape.scrollWidth <= shortLandscape.width + 1, true);
  assert.equal(shortLandscape.copy.top >= shortLandscape.header.bottom - 1, true, JSON.stringify(shortLandscape));
  assert.equal(shortLandscape.copy.bottom <= shortLandscape.footer.top + 1, true, JSON.stringify(shortLandscape));
  assert.equal(shortLandscape.controls.bottom <= shortLandscape.copy.bottom + 1, true, JSON.stringify(shortLandscape));
  assert.equal(await evaluate(`[...document.querySelectorAll('.hotspot')].some((element) => getComputedStyle(element).visibility === 'visible')`), true);
  await screenshot('app-short-landscape-overview.png');
  pass('short landscape keeps controls reachable without covering header or footer');

  await send('Emulation.setDeviceMetricsOverride', { width: 320, height: 568, deviceScaleFactor: 1, mobile: true });
  await jump(0);
  await evaluate(`document.documentElement.style.fontSize = '200%'`);
  await evaluate(`new Promise(resolve => setTimeout(resolve, 200))`);
  await evaluate(`document.querySelector('.story-copy').scrollTop = document.querySelector('.story-copy').scrollHeight`);
  const largeText = await evaluate(`(() => { const rect = (selector) => { const r = document.querySelector(selector).getBoundingClientRect(); return { top: r.top, bottom: r.bottom }; }; return { header: rect('.header'), copy: rect('.story-copy'), controls: rect('#chapter-controls'), footer: rect('.story-footer'), position: getComputedStyle(document.querySelector('#chapter-controls')).position }; })()`);
  assert.equal(largeText.copy.top >= largeText.header.bottom - 1, true, JSON.stringify(largeText));
  assert.equal(largeText.copy.bottom <= largeText.footer.top + 1, true, JSON.stringify(largeText));
  assert.equal(largeText.controls.bottom <= largeText.copy.bottom + 1, true, JSON.stringify(largeText));
  assert.equal(largeText.position, 'static');
  await evaluate(`document.documentElement.style.fontSize = ''`);
  pass('200 percent text keeps the mobile control panel bounded and outside the narrative');

  const readyBeforeCache = await evaluate(`window.__AURA_SITE__.renderer.ready`);
  await evaluate(`window.dispatchEvent(Object.assign(new Event('pagehide'), { persisted: true }))`);
  assert.equal(await evaluate(`window.__AURA_SITE__.renderer.ready`), readyBeforeCache);
  assert.equal(await evaluate(`window.__AURA_SITE__.renderer.disposed`), false);
  pass('bfcache pagehide preserves the live renderer');

  await send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-reduced-motion', value: 'reduce' }] });
  await send('Page.reload');
  await wait(`Boolean(window.__AURA_SITE__?.renderer?.ready)`);
  assert.equal(await evaluate(`window.__AURA_SITE__.state.reduced`), true);
  const phase = await evaluate(`document.querySelector('#product-canvas').dataset.signalPhase`);
  await evaluate(`new Promise(resolve => setTimeout(resolve, 350))`);
  assert.equal(await evaluate(`document.querySelector('#product-canvas').dataset.signalPhase`), phase);
  pass('reduced motion keeps manual 3D but freezes automatic signal phase');

  await evaluate(`window.__AURA_SITE__.renderer.gl.getContext().getExtension('WEBGL_lose_context').loseContext()`);
  await wait(`document.querySelector('#product-stage').dataset.renderer === 'static'`);
  await wait(`document.querySelectorAll('#hotspots .hotspot').length === 0`);
  assert.doesNotMatch(await evaluate(`document.querySelector('#chapter-controls').innerText`), /进入内部|暂停信号|缩小三维视图|放大三维视图/);
  pass('context loss removes stale hotspots and non-functional 3D controls');
  await send('Page.reload');
  await wait(`Boolean(window.__AURA_SITE__?.renderer?.ready)`);

  await send('Page.addScriptToEvaluateOnNewDocument', { source: "const originalGetContext = HTMLCanvasElement.prototype.getContext; HTMLCanvasElement.prototype.getContext = function(type) { if (type === 'webgl2' || type === 'webgl' || type === 'experimental-webgl') return null; return originalGetContext.call(this, type); };" });
  await send('Page.reload');
  await wait(`Boolean(window.__AURA_SITE__)`);
  assert.equal(await evaluate(`document.querySelector('#product-stage').dataset.renderer`), 'static');
  assert.equal(await evaluate(`document.querySelector('#webgl-error').hidden`), false);
  assert.equal(await evaluate(`getComputedStyle(document.querySelector('#signal-chain')).visibility`), 'visible');
  assert.equal(await evaluate(`document.querySelectorAll('#hotspots .hotspot').length`), 0);
  const fallbackControls = await evaluate(`document.querySelector('#chapter-controls').innerText`);
  assert.doesNotMatch(fallbackControls, /进入内部|暂停信号|缩小三维视图|放大三维视图/);
  pass('WebGL failure keeps the static signal chain usable and hides non-functional 3D controls');

  const externalRequests = requests.filter((url) => /^https?:/.test(url) && !url.startsWith(`http://127.0.0.1:${port}/`));
  assert.deepEqual(externalRequests, []);
  pass('all runtime resource requests stay on the local origin');

  const runtimeProblems = events.filter((event) => (
    event.method === 'Runtime.exceptionThrown'
    || (event.method === 'Runtime.consoleAPICalled' && event.params.type === 'error')
    || (event.method === 'Log.entryAdded' && event.params.entry.level === 'error')
    || (event.method === 'Network.loadingFailed')
  ));
  assert.deepEqual(runtimeProblems, []);
  pass('no browser runtime or network errors');
} catch (error) {
  failures.push(String(error.stack || error));
  console.error(error);
} finally {
  console.log(JSON.stringify({ passed, failures }, null, 2));
  socket.close();
  if (browser.exitCode === null && browser.signalCode === null) {
    const closed = once(browser, 'close');
    browser.kill();
    await Promise.race([closed, new Promise((resolveTimeout) => setTimeout(resolveTimeout, 10000))]);
    if (browser.exitCode === null && browser.signalCode === null) browser.kill('SIGKILL');
  }
  await new Promise((resolveClose) => server.close(resolveClose));
  await rm(profile, { recursive: true, force: true, maxRetries: 20, retryDelay: 250 });
  if (failures.length) process.exitCode = 1;
}
