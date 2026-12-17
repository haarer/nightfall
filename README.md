# NIGHTFALL

> *Rain. Neon. A city that is not a city.*

A GPU-rendered audio-visual loop that runs entirely in your browser. No assets, no
dependencies at runtime: a Rust/WASM renderer (wgpu → WebGPU, with a WebGL 2 fallback)
draws a rain-soaked megacity at 3 AM, and an AudioWorklet synthesizes the dark-electronic
score live — 120 BPM, sub-bass, stereo delays — in perfect sync with the image.

The whole scene is one fragment shader. The whole soundtrack is one DSP processor.
Everything else is bootstrap.

![Nightfall window view](docs/cover.jpg)

**[Play it on GitHub Pages →](https://haarer.github.io/nightfall/)**

## The journey

Press the road button (or open `?journey=60` to preview a shot). The trip starts like
every drive through the megacity: wet asphalt, neon, the same pylons you have passed a
hundred times. Some of them look a little… too regular.

Then a cargo vessel the size of a district crosses the sky, and the road — which you
have been following this whole time — is not a road. It follows an artificial gravity
curve. The horizon bends up. The "city" is an interior, and you have been driving on
the inside of a ring habitat the entire time.

![The habitat reveal](docs/journey.jpg)

## Run and publish

**One-time setup:** In **Settings → Pages → Build and deployment**, set **Source** to
**GitHub Actions**. If the workflow is already on `main`, open
**Actions → Build and publish Nightfall → Run workflow** and select `main` to publish.

Push source changes to `src/` (WGSL shaders, Rust) or `web/` (loader, synth), not to
`web/pkg/` — that is generated. GitHub Actions builds the WASM, runs the smoke tests on
every branch push, and publishes only a passing `main` build to Pages.

For a local preview:

```sh
make serve        # cargo build (wasm32) + wasm-bindgen + http://127.0.0.1:8080
make test         # build, then headless-browser smoke tests (needs Node 24 + Chromium)
```

Requirements: Rust stable with the `wasm32-unknown-unknown` target, `wasm-bindgen`
(pinned to the `Cargo.toml` version), Node.js, Chromium or Chrome.

## Controls

| Action | Control |
|---|---|
| Sound on / off | 🔊 button (starts the live score) |
| Begin journey / return to window | road button |
| Pause animation | pause button |
| Fullscreen | expand button |

Controls hide after 3 s of stillness; move the pointer to bring them back.

## How it works

```
src/lib.rs        Rust bootstrap: adapter request, device, render loop glue
src/scene.rs      Uniform block, GPU presentation (direct swapchain / copy fallback)
src/*.wgsl        The whole picture: city, rain, wet road, freighter, habitat
web/main.js       Backend selection, hybrid-GPU workarounds, playback controls
web/synth.js      The entire soundtrack: an AudioWorklet processor (no samples)
web/audio.js      AudioContext wiring + drift-free music clock
```

- **Rendering** — WebGPU preferred (`high-performance` first on hybrid laptops), WebGL 2
  fallback for Firefox and older drivers. On hybrid NVIDIA/int laptops whose display
  driver allocates a shared image the render GPU cannot import, the app transparently
  switches to copy presentation (map + `putImageData`).
- **Audio** — the score is generated per audio block: FM pads, sequenced bass, kick,
  hats, plucks and two cross-fed stereo rooms. The renderer samples *audible* music time
  (output-timestamp extrapolated), so light and sound stay locked, and pauses freeze
  both together.
- **Sync** — the scene reads music time as an input. Swells, the freighter's crossing
  and the reveal are placed against the arrangement's bar grid.

## Tests

`tests/smoke.mjs` is dependency-free (Node built-ins + a minimal CDP client):

- **offline synth** — renders 40 s of score in a vm: no non-finite samples, no clipping,
  not mono, arrangement actually moves, and two renders are bit-identical;
- **boot webgl** — deterministic headless gate (`?backend=webgl`, SwiftShader): boot,
  render loop alive, pause truly stops drawing;
- **journey toggle** — chapter links start the trip, the button returns you;
- **sound toggle** — the worklet starts on the first gesture and suspends again;
- **webgpu** — only when the host has an adapter: proves the copy presentation's pixels
  change while playing and freeze while paused;
- **hygiene** — the shipped bundle must not reference anything over the network.
