import init, { Renderer } from './pkg/nightfall.js';
import { createMusic } from './audio.js';

let canvas = document.querySelector('#scene');
const controls = document.querySelector('#controls');
const sound = document.querySelector('#sound');
const pause = document.querySelector('#pause');
const journey = document.querySelector('#journey');
const fullscreen = document.querySelector('#fullscreen');
const message = document.querySelector('#message');

let music;
let messageTimer;
let idleTimer;

function showControls() {
  document.body.classList.remove('idle');
  clearTimeout(idleTimer);
  idleTimer = setTimeout(() => document.body.classList.add('idle'), 3000);
}

function showError(text, error, fatal = false) {
  if (message.classList.contains('fatal')) return;
  if (error) console.error(error);
  clearTimeout(messageTimer);
  message.textContent = text;
  if (fatal) {
    message.classList.add('fatal');
    controls.hidden = true;
    if (music) music.context.close();
  } else {
    messageTimer = setTimeout(() => { message.textContent = ''; }, 5000);
  }
}

function buttonState(button, active, label) {
  button.classList.toggle('active', active);
  button.title = label;
  button.setAttribute('aria-label', label);
}

function soundOn() {
  return music?.context.state === 'running';
}

function updateSound() {
  const playing = soundOn();
  buttonState(sound, playing, playing ? 'Turn sound off' : 'Turn sound on');
}

sound.addEventListener('click', async () => {
  if (sound.ariaBusy === 'true') return;
  sound.ariaBusy = 'true';
  try {
    if (!music) {
      music = await createMusic();
      if (message.classList.contains('fatal')) {
        await music.context.close();
        return;
      }
      music.context.addEventListener('statechange', updateSound);
    } else if (soundOn()) {
      await music.context.suspend();
    } else {
      await music.context.resume();
    }
  } catch (error) {
    showError('Could not change sound playback. Check your browser’s audio permissions.', error);
  } finally {
    sound.ariaBusy = 'false';
    updateSound();
  }
});

fullscreen.hidden = !document.fullscreenEnabled;
fullscreen.addEventListener('click', async () => {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else await document.documentElement.requestFullscreen();
  } catch (error) {
    showError('Fullscreen is unavailable in this window.', error);
  }
});
document.addEventListener('fullscreenchange', () => {
  const active = Boolean(document.fullscreenElement);
  buttonState(fullscreen, active, active ? 'Exit fullscreen' : 'Enter fullscreen');
  showControls();
});

function fitCanvas() {
  const w = canvas.clientWidth;
  const h = canvas.clientHeight;
  if (!w || !h) return false;
  const scale = Math.min(devicePixelRatio, Math.sqrt(2_500_000 / (w * h)));
  const width = Math.max(1, Math.floor(w * scale));
  const height = Math.max(1, Math.floor(h * scale));
  if (canvas.width === width && canvas.height === height) return false;
  canvas.width = width;
  canvas.height = height;
  return true;
}

// Some drivers provide an adapter but lose the swapchain on the first submit.
// Sample once, before the browser discards the frame, never in the render loop.
function checkPresentation() {
  const probe = document.createElement('canvas');
  probe.width = probe.height = 16;
  const ctx = probe.getContext('2d', { willReadFrequently: true });
  ctx.drawImage(canvas, 0, 0, 16, 16);
  const pixels = ctx.getImageData(0, 0, 16, 16).data;
  for (let i = 4; i < pixels.length; i += 4) {
    if (pixels[i] !== pixels[0] || pixels[i + 1] !== pixels[1] || pixels[i + 2] !== pixels[2]) return;
  }
  throw new Error('The first frame was blank.');
}

// On hybrid systems the display driver may allocate a shared image that the
// rendering GPU cannot import. Copy only the final RGBA pixels in that case.
async function presentCopy(buffer) {
  await buffer.mapAsync(GPUMapMode.READ);
  try {
    const pixels = new Uint8ClampedArray(buffer.getMappedRange());
    // WebGPU rows are padded to 256 bytes. Canvas clips the extra columns.
    const stride = pixels.length / (4 * canvas.height);
    const image = new ImageData(pixels, stride, canvas.height);
    canvas.getContext('2d', { alpha: false, willReadFrequently: true }).putImageData(image, 0, 0);
  } finally {
    buffer.unmap();
  }
}

function replaceCanvas() {
  const replacement = canvas.cloneNode(false);
  canvas.replaceWith(replacement);
  canvas = replacement;
}

async function createRenderer(mode, copy = false) {
  const renderer = await Renderer.create(canvas, mode, copy);
  const webgl = mode === 'webgl2';
  const info = renderer.adapter_info();
  const gpu = [info?.vendor, info?.architecture].filter(Boolean).join(' ');
  const path = webgl ? mode : `webgpu (${mode}, ${copy ? 'copy' : 'direct'}) ${gpu}`;
  try {
    const buffer = renderer.render(0, -1, -1);
    if (buffer) await presentCopy(buffer);
    checkPresentation();
  } catch (error) {
    renderer.free();
    // Only retry a device which initialized but failed to present. If there
    // was no adapter, selectRenderer proceeds straight to the next preference.
    if (!webgl && !copy) {
      console.warn(`Nightfall: ${path} failed, trying private texture.`, error);
      replaceCanvas();
      return createRenderer(mode, true);
    }
    throw error;
  }
  canvas.dataset.backend = webgl ? 'webgl2' : 'webgpu';
  canvas.dataset.presentation = copy ? 'copy' : 'direct';
  console.info(`Nightfall: ${path}`.trim());
  return renderer;
}

async function selectRenderer() {
  const options = new URLSearchParams(location.search);
  if (navigator.gpu && options.get('backend') !== 'webgl') {
    const preferences = ['high-performance', 'low-power'];
    if (options.get('gpu') === 'low-power') preferences.reverse();
    for (const preference of preferences) {
      try {
        return await createRenderer(preference, options.get('present') === 'copy');
      } catch (error) {
        console.warn(`Nightfall: WebGPU (${preference}) failed.`, error);
        replaceCanvas();
      }
    }
  }
  if (!canvas.getContext('webgl2', { antialias: false })) {
    throw new Error('No WebGL 2 context. Check hardware acceleration in chrome://gpu or Firefox about:support.');
  }
  return createRenderer('webgl2');
}

async function start() {
  await init();
  fitCanvas();
  const renderer = await selectRenderer();
  canvas.addEventListener('webglcontextlost', () => {
    showError('WebGL 2 context lost. Reload to restart Nightfall.', null, true);
  });
  let sceneSeconds = 0;
  // A chapter link can preview a particular shot without seeking the soundtrack.
  const chapter = new URLSearchParams(location.search).get('journey');
  let travelling = chapter !== null;
  let departure = -Math.min(80, Math.max(0, Number(chapter) || 0));
  let changed = true;
  function showMode() {
    buttonState(journey, travelling, travelling ? 'Return to window' : 'Begin journey');
    journey.setAttribute('aria-pressed', String(travelling));
  }
  showMode();
  journey.addEventListener('click', () => {
    travelling = !travelling;
    departure = sceneSeconds;
    changed = true;
    showMode();
    requestDraw();
  });
  let previousTime;
  let paused = false;
  let needsResize = true;
  let frameId = null;

  function requestDraw() {
    if (frameId === null) frameId = requestAnimationFrame(draw);
  }

  async function draw(now) {
    try {
      const resized = needsResize && fitCanvas();
      needsResize = false;
      if (resized) renderer.resize(canvas.width, canvas.height);
      if (!paused) {
        if (previousTime !== undefined) sceneSeconds += (now - previousTime) / 1000;
        previousTime = now;
      }
      if (!paused || resized || changed) {
        const buffer = renderer.render(sceneSeconds, soundOn() ? music.time() : -1,
          travelling ? sceneSeconds - departure : -1);
        changed = false;
        // Keep at most one frame in flight, including while resizing or pausing.
        if (buffer) await presentCopy(buffer);
      }
      frameId = null;
      if (!paused || needsResize || changed) requestDraw();
    } catch (error) {
      showError(`${canvas.dataset.backend} rendering stopped: ${error.message ?? error}`, error, true);
    }
  }

  document.addEventListener('visibilitychange', () => {
    // Don't skip the crossing if the viewer briefly switches tabs.
    previousTime = undefined;
  });

  function resize() {
    needsResize = true;
    requestDraw();
  }

  // Moving between screens can change the pixel ratio without changing the CSS box.
  function watchPixelRatio() {
    matchMedia(`(resolution: ${devicePixelRatio}dppx)`).addEventListener('change', () => {
      watchPixelRatio();
      resize();
    }, { once: true });
  }
  watchPixelRatio();
  new ResizeObserver(resize).observe(canvas);

  pause.addEventListener('click', () => {
    paused = !paused;
    previousTime = undefined;
    buttonState(pause, paused, paused ? 'Resume animation' : 'Pause animation');
    if (!paused) requestDraw();
  });

  for (const event of ['pointermove', 'pointerdown', 'keydown', 'focusin']) {
    document.addEventListener(event, showControls);
  }
  controls.hidden = false;
  showControls();
  requestDraw();
}

start().catch(error => {
  showError(`Could not start Nightfall. ${error.message ?? error}`, error, true);
});
