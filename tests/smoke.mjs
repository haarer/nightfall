#!/usr/bin/env node
/**
 * NIGHTFALL smoke harness.
 *
 *   node tests/smoke.mjs [--browser=/usr/bin/chromium] [--enable-webgpu]
 *
 * Dependency-free: Node built-ins only (http, crypto, fs, vm, child_process).
 * Drives the app in headless Chromium via the Chrome DevTools Protocol using a
 * minimal built-in WebSocket client — no npm packages.
 *
 * Design
 *  - The shipped files in web/ are NEVER modified. A rAF counter is injected
 *    through Page.addScriptToEvaluateOnNewDocument (page scope only) so the
 *    harness can observe the render loop without touching the product.
 *  - The WebGL 2 scenario is the deterministic gate: it runs on any machine
 *    via SwiftShader and never touches WebGPU (?backend=webgl).
 *  - The WebGPU scenario is skipped (never failed) when the host has no
 *    adapter, and verified end-to-end when one exists — including pixel
 *    content in copy-presentation mode, where the canvas is CPU-backed.
 *  - The synth scenario renders the AudioWorklet processor offline in a vm:
 *    silence, clipping, non-mono output, determinism and arrangement dynamics.
 *  - Exits nonzero on the first failing check list. Nothing is masked.
 */

import { createServer } from 'node:http';
import { readFile, mkdtemp, rm } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';

const argv = process.argv.slice(2);
const argOf = (name) => {
  const a = argv.find((s) => s.startsWith(name));
  return a ? a.slice(name.length + 1) : null;
};
const enableWebgpu = argv.includes('--enable-webgpu');
const REPO = dirname(dirname(fileURLToPath(import.meta.url)));
const WEB = join(REPO, 'web');
const BROWSER_CANDIDATES = [
  argOf('--browser'),
  process.env.NIGHTFALL_CHROME,
  '/usr/sbin/chromium',
  '/usr/bin/chromium',
  '/usr/bin/chromium-browser',
  '/usr/bin/google-chrome',
].filter(Boolean);

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let failures = 0;
function fail(name, cause) {
  failures++;
  console.error(`FAIL  ${name}: ${cause}`);
}
function pass(name, detail = '') {
  console.log(`PASS  ${name}${detail ? ' — ' + detail : ''}`);
}
function skip(name, reason) {
  console.log(`SKIP  ${name} — ${reason}`);
}

// ---------------------------------------------------------------- tiny CDP
class CDP {
  static async connect(wsUrl) {
    const ws = new WebSocket(wsUrl);
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        ws.close();
        reject(new Error('devtools socket connect timeout'));
      }, 5000);
      ws.addEventListener('open', () => { clearTimeout(timer); resolve(); }, { once: true });
      ws.addEventListener('error', () => { clearTimeout(timer); reject(new Error('devtools socket failed to open')); }, { once: true });
    });
    const cdp = new CDP(ws);
    ws.addEventListener('message', (event) => cdp._onMessage(String(event.data)));
    ws.addEventListener('close', () => {
      for (const { reject, timer } of cdp.pending.values()) {
        clearTimeout(timer);
        reject(new Error('devtools socket closed'));
      }
      cdp.pending.clear();
    });
    return cdp;
  }
  constructor(ws) {
    this.ws = ws;
    this.nextId = 1;
    this.pending = new Map();
    this.sessionHandlers = new Map();
  }
  _onMessage(data) {
    const msg = JSON.parse(data);
    if (msg.id !== undefined && this.pending.has(msg.id)) {
      const pending = this.pending.get(msg.id);
      clearTimeout(pending.timer);
      this.pending.delete(msg.id);
      msg.error ? pending.reject(new Error(JSON.stringify(msg.error))) : pending.resolve(msg.result);
    } else if (msg.method) {
      for (const handler of this.sessionHandlers.get(msg.sessionId || null) || []) handler(msg);
    }
  }
  send(method, params = {}, sessionId) {
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        if (this.pending.delete(id)) reject(new Error(`CDP timeout: ${method}`));
      }, 20000);
      this.pending.set(id, { resolve, reject, timer });
      try {
        this.ws.send(JSON.stringify({ id, method, params, sessionId }));
      } catch (error) {
        clearTimeout(timer);
        reject(error);
      }
    });
  }
  onEvent(sessionId, handler) {
    const sid = sessionId || null;
    if (!this.sessionHandlers.has(sid)) this.sessionHandlers.set(sid, []);
    this.sessionHandlers.get(sid).push(handler);
  }
  close() {
    try { this.ws.close(); } catch { /* ignore */ }
  }
}

class Browser {
  static async launch(execPath, port, profileDir) {
    const args = [
      '--headless',
      `--user-data-dir=${profileDir}`,
      `--remote-debugging-port=${port}`,
      '--remote-debugging-address=127.0.0.1',
      '--no-sandbox',
      '--disable-dev-shm-usage',
      '--no-first-run',
      '--no-default-browser-check',
      '--window-size=900,600',
      '--mute-audio',
      '--autoplay-policy=no-user-gesture-required',
      // Headless windows can be treated as occluded, which freezes rAF.
      '--disable-backgrounding-occluded-windows',
      '--disable-renderer-backgrounding',
      '--disable-background-timer-throttling',
    ];
    // CI runners have no GPU: --enable-unsafe-swiftshader lets Chrome's bundled
    // software ANGLE provide WebGL 2. Do NOT add --disable-gpu — with it, recent
    // Google Chrome refuses WebGL contexts entirely (verified on Actions).
    args.push('--enable-unsafe-swiftshader', '--use-gl=angle', '--use-angle=swiftshader');
    if (enableWebgpu) args.push('--enable-unsafe-webgpu',
      '--enable-features=Vulkan', '--use-vulkan=swiftshader');
    args.push('about:blank');
    const proc = spawn(execPath, args, { stdio: ['ignore', 'pipe', 'pipe'] });
    const stderr = [];
    proc.stderr.on('data', (d) => stderr.push(d.toString()));
    let version = null;
    for (let i = 0; i < 100; i++) {
      try {
        version = await (await fetch(`http://127.0.0.1:${port}/json/version`)).json();
        break;
      } catch { await sleep(100); }
    }
    if (!version) {
      try { proc.kill('SIGKILL'); } catch { /* ignore */ }
      throw new Error(`chromium did not expose DevTools on :${port}\n${stderr.join('').slice(0, 2000)}`);
    }
    const cdp = await CDP.connect(version.webSocketDebuggerUrl);
    const b = new Browser(cdp);
    b.proc = proc;
    return b;
  }
  constructor(cdp) { this.cdp = cdp; }
  async kill() {
    try { await this.cdp.close(); } catch { /* ignore */ }
    try { this.proc.kill('SIGTERM'); } catch { /* ignore */ }
    await sleep(200);
    try { this.proc.kill('SIGKILL'); } catch { /* ignore */ }
  }
}

// ---------------------------------------------------------------- static server
const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.wasm': 'application/wasm',
};
async function serveDir(dir) {
  const server = createServer(async (req, res) => {
    let path = decodeURIComponent((req.url || '/').split('?')[0]);
    if (path === '/') path = '/index.html';
    try {
      const data = await readFile(join(dir, path));
      // A wrong Content-Type on index.html makes Chrome "download" the page.
      res.writeHead(200, { 'Content-Type': MIME[path.slice(path.lastIndexOf('.'))] || 'application/octet-stream' });
      res.end(data);
    } catch {
      res.writeHead(404);
      res.end('not found');
    }
  });
  await new Promise((res) => server.listen(0, '127.0.0.1', res));
  return { server, port: server.address().port };
}

// ---------------------------------------------------------------- page context
function makePageContext(cdp, sessionId) {
  const evalIn = async (expression) => {
    let lastErr;
    for (let attempt = 0; attempt < 30; attempt++) {
      try {
        const r = await cdp.send(
          'Runtime.evaluate',
          { expression, returnByValue: true, awaitPromise: true },
          sessionId
        );
        if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text);
        return r.result.value;
      } catch (e) {
        lastErr = e;
        if (!/context was destroyed|Execution context/i.test(e.message)) throw e;
        await sleep(100);
      }
    }
    throw lastErr;
  };
  const poll = async (expression, timeout, label) => {
    const deadline = Date.now() + timeout;
    for (;;) {
      try {
        const value = await evalIn(`(${expression})`);
        if (value) return value;
      } catch { /* still navigating or document not yet the app */ }
      if (Date.now() > deadline) throw new Error(`timed out after ${timeout}ms waiting for: ${label}`);
      await sleep(100);
    }
  };
  return { eval: evalIn, poll };
}

async function openPage(browser, url) {
  const { targetId } = await browser.cdp.send('Target.createTarget', { url });
  // The renderer can lag; attach once the target actually answers.
  let sessionId = null;
  let lastAttachError;
  for (let attempt = 0; attempt < 20 && !sessionId; attempt++) {
    try {
      sessionId = (await browser.cdp.send('Target.attachToTarget', { targetId, flatten: true })).sessionId;
    } catch (e) {
      lastAttachError = e;
      await sleep(250);
    }
  }
  if (!sessionId) throw new Error(`could not attach to page target: ${lastAttachError?.message}`);
  const page = makePageContext(browser.cdp, sessionId);
  const enable = (domain) => browser.cdp.send(domain + '.enable', {}, sessionId)
    .catch(() => sleep(300).then(() => browser.cdp.send(domain + '.enable', {}, sessionId)));
  await Promise.all(['Runtime', 'Log', 'Network'].map(enable));
  await browser.cdp.send('Page.enable', {}, sessionId);
  // A headless GPU-composited page may emit zero BeginFrames without a
  // visible consumer (observed with google-chrome on GitHub Actions: the
  // app boots but rAF never ticks). A live screencast makes the renderer
  // produce frames, so the animation loop runs like on a real window.
  const screencast = await browser.cdp.send('Page.startScreencast', { everyNthFrame: 1 }, sessionId)
    .then(() => true, () => false);
  const problems = [];
  browser.cdp.onEvent(sessionId, (msg) => {
    if (msg.method === 'Page.screencastFrame') {
      browser.cdp.send('Page.screencastFrameAck', { sessionId: msg.params.sessionId }, sessionId)
        .catch(() => { /* session gone */ });
    } else if (msg.method === 'Runtime.exceptionThrown') {
      const d = msg.params.exceptionDetails;
      problems.push(d.exception?.description || d.text);
    } else if (msg.method === 'Runtime.consoleAPICalled' && msg.params.type === 'error') {
      problems.push((msg.params.args || []).map((a) => a.value ?? a.description ?? '').join(' '));
    } else if (msg.method === 'Log.entryAdded' && msg.params.entry.level === 'error' &&
               !/favicon/i.test(msg.params.entry.text)) {
      problems.push(msg.params.entry.text);
    }
  });
  return { page, problems, targetId, sessionId, screencast };
}

const READY = `(() => {
  const m = document.querySelector('#message'), c = document.querySelector('#scene');
  return { fatal: m.classList.contains('fatal'), msg: m.textContent,
           ready: !document.querySelector('#controls').hidden,
           backend: c.dataset.backend, presentation: c.dataset.presentation };
})()`;

// Waits until the app finished startup (controls visible or fatal shown).
async function waitReady(page) {
  await page.poll(`${READY}.ready||${READY}.fatal`, 60000, 'controls or fatal message');
  const state = await page.eval(READY);
  if (state.fatal) throw new Error(`fatal message: ${state.msg}`);
  return state;
}

// Observe the render loop without touching the shipped sources. The app calls
// requestAnimationFrame every frame, so wrapping it after boot still counts.
const attachRafCounter = (page) => page.eval(`(() => {
  window.__rafCount = 0;
  const raf = window.requestAnimationFrame.bind(window);
  window.requestAnimationFrame = (cb) => raf((t) => { window.__rafCount++; return cb(t); });
})()`);
const rafCount = (page) => page.eval('window.__rafCount');

async function withPage(browser, url, name, body) {
  const ctx = await openPage(browser, url);
  try {
    const detail = await body(ctx.page);
    if (ctx.problems.length) throw new Error(`console/network errors: ${ctx.problems.slice(0, 3).join(' | ')}`);
    pass(name, detail);
  } catch (e) {
    let diag = '';
    try { diag = `; state ${JSON.stringify(await ctx.page.eval(READY))}`; } catch { /* page gone */ }
    if (ctx.problems.length) diag += `; console ${ctx.problems.slice(0, 3).join(' | ')}`;
    fail(name, `${e.message}${diag}`);
  } finally {
    if (ctx.screencast) {
      try { await browser.cdp.send('Page.stopScreencast', {}, ctx.sessionId); } catch { /* ignore */ }
    }
    try { await browser.cdp.send('Target.closeTarget', { targetId: ctx.targetId }); } catch { /* ignore */ }
  }
}

// ---------------------------------------------------------------- scenarios
// Deterministic gate: WebGL 2, no WebGPU touched (?backend=webgl).
async function scenarioWebgl(browser, baseUrl) {
  await withPage(browser, baseUrl + '/?backend=webgl', 'boot webgl', async (page) => {
    const state = await waitReady(page);
    if (state.backend !== 'webgl2') throw new Error(`backend is ${state.backend}, expected webgl2`);
    await attachRafCounter(page);
    const a = await rafCount(page);
    await sleep(400);
    const b = await rafCount(page);
    if (b <= a) throw new Error(`render loop stalled while playing (rAF ${a} -> ${b})`);
    await page.eval(`document.querySelector('#pause').click()`);
    await sleep(150); // let the final in-flight frame land
    const c = await rafCount(page);
    await sleep(600);
    const d = await rafCount(page);
    if (d !== c) throw new Error(`paused page kept drawing (rAF ${c} -> ${d})`);
    await page.eval(`document.querySelector('#pause').click()`);
    await sleep(400);
    const e = await rafCount(page);
    if (e <= d) throw new Error(`render loop did not restart after resume (rAF ${d} -> ${e})`);
    return `backend ${state.backend}, presentation ${state.presentation}`;
  });
}

async function scenarioJourney(browser, baseUrl) {
  await withPage(browser, baseUrl + '/?backend=webgl&journey=74', 'journey toggle', async (page) => {
    await waitReady(page);
    const pressed = await page.eval(`document.querySelector('#journey').getAttribute('aria-pressed')`);
    if (pressed !== 'true') throw new Error(`?journey=74 did not start the journey (aria-pressed ${pressed})`);
    await attachRafCounter(page);
    await page.eval(`document.querySelector('#journey').click()`);
    await sleep(150);
    const off = await page.eval(`document.querySelector('#journey').getAttribute('aria-pressed')`);
    if (off !== 'false') throw new Error(`journey button did not return to the window (aria-pressed ${off})`);
    const a = await rafCount(page);
    await sleep(400);
    const b = await rafCount(page);
    if (b <= a) throw new Error(`render loop stalled after journey toggle (rAF ${a} -> ${b})`);
    return 'chapter start, return to window, loop alive';
  });
}

async function scenarioSound(browser, baseUrl) {
  await withPage(browser, baseUrl + '/?backend=webgl', 'sound toggle', async (page) => {
    await waitReady(page);
    await page.eval(`document.querySelector('#sound').click()`);
    await page.poll(`document.querySelector('#sound').getAttribute('aria-label') === 'Turn sound off'`,
      10000, 'audio worklet to start');
    await page.eval(`document.querySelector('#sound').click()`);
    await page.poll(`document.querySelector('#sound').getAttribute('aria-label') === 'Turn sound on'`,
      10000, 'audio to suspend');
    return 'worklet starts on gesture and suspends again';
  });
}

// Only exercised when the host offers an adapter; never gates CI.
async function scenarioWebgpu(browser, baseUrl) {
  // Probe for an adapter on the app origin (navigator.gpu needs a secure
  // context; about:blank has none) before demanding the WebGPU path.
  const { targetId } = await browser.cdp.send('Target.createTarget', { url: baseUrl + '/?backend=webgl' });
  const { sessionId } = await browser.cdp.send('Target.attachToTarget', { targetId, flatten: true });
  const probe = makePageContext(browser.cdp, sessionId);
  let adapter = null;
  try {
    adapter = await probe.eval(`(async () => {
      if (!navigator.gpu) return null;
      const a = await navigator.gpu.requestAdapter({ powerPreference: 'high-performance' });
      return a ? 'adapter' : null;
    })()`);
  } catch { /* no adapter info */ }
  try { await browser.cdp.send('Target.closeTarget', { targetId }); } catch { /* ignore */ }
  if (!adapter) {
    skip('webgpu', 'host chromium has no WebGPU adapter (pass --enable-webgpu to try swiftshader)');
    return;
  }
  await withPage(browser, baseUrl + '/?present=copy', 'webgpu copy presentation', async (page) => {
    const state = await waitReady(page);
    if (state.backend !== 'webgpu') throw new Error(`webgpu unavailable despite adapter: fell back to ${state.backend}`);
    if (state.presentation !== 'copy') throw new Error(`expected copy presentation, got ${state.presentation}`);
    const sample = `(() => {const c=document.querySelector('#scene');return c.toDataURL()})()`;
    const first = await page.eval(sample);
    await sleep(500);
    const second = await page.eval(sample);
    if (first === second) throw new Error('copy presentation produced identical frames 500ms apart');
    await page.eval(`document.querySelector('#pause').click()`);
    await sleep(400);
    const pausedA = await page.eval(sample);
    await sleep(500);
    const pausedB = await page.eval(sample);
    if (pausedA !== pausedB) throw new Error('paused copy presentation kept changing pixels');
    return 'cpu-backed pixels change while playing, freeze while paused';
  });
}

// ---------------------------------------------------------------- offline synth
function loadSynth(sampleRate) {
  let Synth;
  // The real base class supplies `port`; the offline stand-in only needs it to swallow writes.
  new Function('sampleRate', 'currentFrame', 'AudioWorkletProcessor', 'registerProcessor',
    readFileSync(join(REPO, 'web/synth.js'), 'utf8'))(sampleRate, 0,
    class { constructor() { this.port = { postMessage() { } }; } }, (name, C) => { Synth = C; });
  return Synth;
}

// ---------------------------------------------------------------- hygiene
function scenarioHygiene() {
  const name = 'web assets self-contained';
  const files = ['index.html', 'main.js', 'audio.js', 'synth.js', 'style.css', 'pkg/nightfall.js'];
  const wasm = join(WEB, 'pkg/nightfall_bg.wasm');
  try {
    for (const f of files) {
      if (!existsSync(join(WEB, f))) throw new Error(`missing ${f} — run make build`);
    }
    if (!existsSync(wasm) || readFileSync(wasm).length < 100_000) throw new Error('pkg/nightfall_bg.wasm missing or tiny — run make build');
    // Quote-delimited http(s) URLs would fetch an external resource at
    // runtime. xmlns declarations and // comments are inert.
    const external = /["'`(]https?:\/\/(?!www\.w3\.org)[^"'`\s)]+/;
    for (const f of files) {
      const text = readFileSync(join(WEB, f), 'utf8');
      const url = text.split('\n').filter((l) => !/^\s*(\/\/|\*)/.test(l)).join('\n').match(external);
      if (url) throw new Error(`${f} references an external resource: ${url[0]}`);
      if (/localhost|127\.0\.0\.1/.test(text)) throw new Error(`${f} references localhost`);
    }
  } catch (e) {
    return fail(name, e.message);
  }
  pass(name, `${files.length + 1} files, no runtime network references`);
}

// ---------------------------------------------------------------- main
async function main() {
  const browserPath = BROWSER_CANDIDATES.find(existsSync);
  if (!browserPath) throw new Error(`no chromium found — tried: ${BROWSER_CANDIDATES.join(', ')}`);
  console.log(`browser: ${browserPath}`);

  const synthDetail = scenarioSynthRun();
  if (synthDetail) pass('synth offline', synthDetail);

  scenarioHygiene();
  if (failures) console.log('skipping browser: offline checks already failed');
  else {
    const { server, port } = await serveDir(WEB);
    const profile = await mkdtemp(join(tmpdir(), 'nightfall-smoke-'));
    const browser = await Browser.launch(browserPath, 9223 + (process.pid % 500), profile);
    const baseUrl = `http://127.0.0.1:${port}`;
    try {
      await scenarioWebgl(browser, baseUrl);
      await scenarioJourney(browser, baseUrl);
      await scenarioSound(browser, baseUrl);
      await scenarioWebgpu(browser, baseUrl);
    } finally {
      await browser.kill();
      await rm(profile, { recursive: true, force: true });
      server.close();
    }
  }
  if (failures) {
    console.error(`\n${failures} smoke failure(s)`);
    process.exit(1);
  }
  console.log('\nall smoke checks passed');
}

function scenarioSynthRun() {
  const Synth = loadSynth(48000);
  const render = () => {
    const proc = new Synth();
    const l = new Float32Array(128), r = new Float32Array(128);
    let peak = 0, power = 0, side = 0;
    const digests = [], dbs = [];
    let window = 0;
    const seconds = 40;
    for (let n = 0; n < 48 * seconds; n++) {
      proc.process(null, [[l, r]]);
      for (let i = 0; i < 128; i++) {
        if (!Number.isFinite(l[i]) || !Number.isFinite(r[i])) throw new Error(`non-finite sample at ${n * 128 + i}`);
        peak = Math.max(peak, Math.abs(l[i]), Math.abs(r[i]));
        power += 0.25 * (l[i] + r[i]) ** 2;
        side += 0.25 * (l[i] - r[i]) ** 2;
        window += 0.5 * (l[i] * l[i] + r[i] * r[i]);
      }
      if ((n + 1) % 400 === 0) { // 400 blocks of 128 samples = 10 s per digest
        digests.push(createHash('sha256').update(Buffer.from(l.buffer)).digest('hex'));
        dbs.push(10 * Math.log10(window / (48000 / 5)));
        window = 0;
      }
    }
    return { peak, power, side, digests, dbs };
  };
  let a, b;
  try {
    a = render();
    b = render();
  } catch (e) {
    fail('synth offline', e.message);
    return null;
  }
  const width = 10 * Math.log10(a.side / a.power);
  const spread = Math.max(...a.dbs) - Math.min(...a.dbs);
  const problems = [];
  if (!(a.peak > 0.2 && a.peak < 0.99)) problems.push(`peak ${a.peak.toFixed(3)} outside (0.2, 0.99) — silent or clipping`);
  if (a.side / a.power < 1e-3) problems.push(`effectively mono (side/center ${width.toFixed(1)} dB)`);
  if (spread < 1.5) problems.push(`arrangement too static — ${spread.toFixed(1)} dB spread across 40s`);
  if (a.digests.join('') !== b.digests.join('')) problems.push('two renders of the same score differ');
  if (problems.length) {
    fail('synth offline', problems.join('; '));
    return null;
  }
  return `peak ${a.peak.toFixed(3)}, width ${width.toFixed(1)} dB, spread ${spread.toFixed(1)} dB, deterministic`;
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
