# NIGHTFALL

> *Rain. Neon. A city that is not a city.*

A GPU-rendered audio-visual loop that runs entirely in your browser. No assets, no
dependencies at runtime: a Rust/WASM renderer (wgpu → WebGPU, with a WebGL 2 fallback)
draws a rain-soaked megacity at 3 AM, and an AudioWorklet synthesizes the dark-electronic
score live — 120 BPM, sub-bass, stereo delays — in perfect sync with the image.

The skyline is a procedural 3D city. Start the journey to see the nearby pylons
slide past the distant towers. The whole soundtrack is one DSP processor.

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
src/scene.rs      Camera path, projection and music timing
src/city.rs       Procedural buildings, pylons and elevated walkways
src/freighter.rs  Hull mesh, cargo bays, bridge and ion drives
src/output.rs     GPU presentation (direct swapchain / copy fallback)
src/*.wgsl        The whole picture: city, rain, wet road, freighter, habitat
web/main.js       Backend selection, hybrid-GPU workarounds, playback controls
web/synth.js      The entire soundtrack: an AudioWorklet processor (no samples)
web/audio.js      AudioContext wiring + drift-free music clock
```

- **Skyline and freighter** — the ship and buildings share a depth buffer.
  Watch the bow pass behind the pylons and the four engines come into view
  as the ship recedes. The wet road reflects the same 3D geometry, distorted
  by ripples and surface roughness. The habitat remains a procedural sky effect.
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

## Development

### Set up the build toolchain

Run these commands from the repository root on the machine where you run `make`.
You need Make, stable Rust with Cargo, and Python 3 for the preview server.

Install the WebAssembly standard library for **your active Rust compiler**:

- **Rust installed with rustup:** `rustup target add wasm32-unknown-unknown`
- **Arch Linux / CachyOS system Rust:** install `rust-wasm` alongside the matching
  `rust` package. On an up-to-date system, run `sudo pacman -S --needed rust-wasm`.

If the build reports **E0463: can't find crate for `core`** or `std`, check
`rustc --print sysroot`. A target added with rustup won't help a build using
the system compiler under `/usr`, and vice versa.

The `wasm-bindgen` CLI must match the **exact** version pinned in `Cargo.toml`.
If `wasm-bindgen --version` is missing or differs, install the pinned version:

```sh
version=$(sed -n 's/^wasm-bindgen = "=\(.*\)"/\1/p' Cargo.toml)
cargo install wasm-bindgen-cli --version "$version" --locked
```

Make sure Cargo's binary directory (normally `$HOME/.cargo/bin`) is on `PATH`
before any other `wasm-bindgen` installation.

### Build and preview

```sh
make serve             # build and serve at http://127.0.0.1:8080
make serve PORT=8081   # use a different port
```

While the server runs, edit `web/` files and reload the page. After Rust or WGSL
changes, run `make build` in a second terminal before reloading. The build generates
`web/pkg/`; don't edit or commit it. To preview an existing build without Cargo,
run `python3 -m http.server 8080 --bind 127.0.0.1 --directory web`.

Use `?journey=36` to inspect the freighter crossing or `?journey=74` for the
habitat reveal. Add `&backend=webgl` to force WebGL 2 or `&present=copy` to
exercise WebGPU's copy presentation on a supported browser.

### Tests

Run `make test` with Node.js 24 and Chromium or Chrome installed. The tests
start their own local server; `make serve` doesn't need to be running.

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

## Publishing to GitHub Pages

In **Settings → Pages → Build and deployment**, set **Source** to **GitHub Actions**.
GitHub Actions builds the WASM and runs the smoke tests on every branch push.
Only a passing `main` build is published. To publish manually, open
**Actions → Build and publish Nightfall → Run workflow** and select `main`.
