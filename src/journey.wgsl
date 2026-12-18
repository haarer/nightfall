
// The deck starts banking only after the freighter has cleared the pylons.
fn bank() -> f32 { return smoothstep(53.0, 72.0, scene.journey); }
fn reveal() -> f32 { return smoothstep(57.0, 74.0, scene.journey); }
fn dolly() -> f32 {
    return 1.0 + 0.21 * smoothstep(0.0, 54.0, scene.journey) + 1.25 * bank();
}
fn deckSpace(p: vec2f) -> vec2f {
    let angle = bank() * 0.18;
    let c = cos(angle);
    let s = sin(angle);
    return mat2x2f(c, -s, s, c) * p;
}
fn roadAxis(y: f32) -> f32 {
    return 0.282 * bank() * exp(min(y, 0.0) * 13.0);
}
fn odometer() -> f32 {
    let t = max(0.0, scene.journey);
    return 1.65 * (t - 1.6 * (1.0 - exp(-t / 1.6)));
}

fn box(p: vec2f, halfSize: vec2f) -> f32 {
    let d = abs(p) - halfSize;
    return 1.0 - smoothstep(-0.65, 0.65, max(d.x, d.y) * scene.viewport.y);
}

// Derivative-aware band: a hard procedural edge that fades over one pixel
// instead of snapping, so patterns survive at any ship scale or speed.
fn band(d: f32, halfWidth: f32, w: f32) -> f32 {
    return 1.0 - smoothstep(halfWidth, halfWidth + max(w, 1e-6), abs(d));
}
// The same band folded into 1-unit cells of u.
fn wave(u: f32, halfWidth: f32, w: f32) -> f32 {
    return band(fract(u) - 0.5, halfWidth, w);
}

// Port view: a stepped bow to the left, exposed cargo cradles on the spine,
// an elevated bridge and staggered ion drives at the stern.
fn freighter(p: vec2f, background: vec3f) -> vec3f {
    let t = scene.journey - 36.0;
    let x = p.x + t * 0.094;
    let y = p.y - 0.353 - 0.052 * x + 0.0016 * t;
    let v = vec2f(x, y);
    if x < -0.55 || x > 0.84 || abs(y) > 0.21 { return background; }
    let keel = box(v, vec2f(0.415, 0.034));
    let bow = box(v + vec2f(0.359, 0.007), vec2f(0.106 - abs(y + 0.007) * 0.86, 0.059));
    let aft = box(v - vec2f(0.325, 0.011), vec2f(0.072, 0.087));
    let bridge = max(box(v - vec2f(0.31, 0.103), vec2f(0.025, 0.021)),
                     box(v - vec2f(0.301, 0.122), vec2f(0.051, 0.008)));
    let crane = box(v - vec2f(0.327, 0.139), vec2f(0.0013, 0.029));
    let rack = (x + 0.267) * 19.0;
    let bay = floor(rack);
    let height = 0.076 - grain(vec2f(bay, 7.0)) * 0.021;
    let container = box(vec2f(fract(rack) - 0.5, y), vec2f(0.467, height))
                  * box(v, vec2f(0.26, 0.09));
    let drive = box(vec2f(x - 0.415, abs(y) - 0.039), vec2f(0.041, 0.022));
    let hull = max(max(max(keel, bow), max(aft, drive)), max(container, max(bridge, crane)));
    // ---- material -------------------------------------------------------
    // All high-frequency patterning below is derivative-aware: wr is the
    // screen slope of the rack coordinate, and pattern frequencies fold
    // toward zero as the ship crosses fast or sits far away, so the flutes
    // blend into gradients instead of breaking into mosaic pixels.
    // rack, x and y are linear in screen position (the ship only translates),
    // so the per-pixel step is analytic: 1 viewport unit per scene.viewport.y
    // pixels. (fwidth here would also be illegal — main reaches this chain
    // through a non-uniform branch.)
    let px = 1.0 / scene.viewport.y;
    let wr = 19.0 * px;
    let wx = px;
    let upper = smoothstep(-0.012, 0.09, y);
    let seamW = wx * 1.2;

    let ribRate = 9.0 / (1.0 + wr * 24.0);
    let ribShade = wave(rack * ribRate, 0.34, wr * ribRate);
    let ribs = wave(rack * ribRate, 0.055, wr * ribRate) * container;
    let bayH = fract(rack) - 0.5;
    let corner = band(abs(bayH) - 0.452, 0.028, wr)
        * (band(y - height + 0.012, 0.012, seamW) + band(y + height - 0.012, 0.012, seamW));

    // Per-bay paint: cold grey with rust-red, deep teal and amber strays.
    let hue = grain(vec2f(bay, 2.0));
    var paint = vec3f(0.012, 0.015, 0.022);
    paint = mix(paint, vec3f(0.058, 0.015, 0.010), step(0.55, hue) * (1.0 - step(0.72, hue)));
    paint = mix(paint, vec3f(0.010, 0.038, 0.042), step(0.72, hue) * (1.0 - step(0.87, hue)));
    paint = mix(paint, vec3f(0.060, 0.037, 0.010), step(0.87, hue));
    let rust = smoothstep(0.60, 0.88, cloud(v * vec2f(52.0, 90.0) + vec2f(bay * 6.7, 0.0)));
    paint = mix(paint, vec3f(0.032, 0.013, 0.007), rust * 0.55);

    // Hull alloy worn by slow noise, streaked beneath the upper band and
    // welded into a panel grid on the flat plates.
    let grime = cloud(v * vec2f(6.5, 13.0) + 11.3);
    let streaks = cloud(vec2f(x * 170.0, y * 7.0));
    let wy = px * 1.05; // y tilts with x by -0.052, so its step is marginally wider
    let seams = wave(x * 23.0, 0.016, wx * 23.0 * 0.9) + wave(y * 29.0, 0.012, wy * 29.0 * 0.9);
    var steel = vec3f(0.0038, 0.0058, 0.0105) * (0.62 + grime * 0.9);
    steel *= 1.0 - 0.42 * upper * smoothstep(0.52, 0.86, streaks);
    steel += ICE * seams * 0.0012;
    // Container lids catch the harbour light; the underside falls into shade.
    let lid = band(y - height + 0.0042, 0.0014, seamW) * container;
    let under = band(y + height - 0.004, 0.005, seamW) * container;
    steel = mix(steel, paint * (0.70 + ribShade * 0.30 - under * 0.30), container);
    steel += ICE * lid * 0.030;

    let edge = line(y - height + 0.002, 0.0013) * container;
    let code = band(bayH - 0.20, 0.085, wr) * band(y - 0.037, 0.0026, seamW) * container;
    let gRate = 7.0 / (1.0 + wr * 30.0);
    let grille = wave(rack * gRate, 0.13, wr * gRate) * line(y - 0.013, 0.019) * container;
    let bayDoor = line(bayH + 0.09, 0.28) * line(y + 0.035, 0.018) * container;
    let rods = (band(bayH + 0.02, 0.007, wr) + band(bayH - 0.02, 0.007, wr)) * bayDoor;
    let rim = line(abs(y) - 0.034, 0.001) * (1.0 - container);
    let lamp = step(0.66, grain(vec2f(bay, 31.0))) * line(y + 0.031, 0.004) * bayDoor;
    steel *= (0.80 + grime * 0.30) * (1.0 - 0.66 * bayDoor);
    steel += ICE * rods * 0.028 + ICE * corner * 0.022;
    steel += ICE * (0.0018 * upper + 0.010 * ribs + 0.006 * grille + 0.002 * seams);
    steel += ICE * (edge * 0.05 + 0.075 * code);
    steel += ROSE * (0.008 * (1.0 - upper) + 0.020 * rust * container);
    steel += ICE * (0.033 * drive + 0.050 * bridge + 0.065 * rim) * (0.55 + grime * 0.5);
    // Bridge glass: a dark band with one lit deck row, so it does not read
    // as a flat grey block against the sky.
    let glass = band(y - 0.115, 0.0075, seamW) * bridge;
    steel = mix(steel, vec3f(0.0012, 0.0022, 0.0055), glass * 0.75);
    steel += vec3f(1.0, 0.43, 0.13) * lamp * 0.43;
    steel += vec3f(0.09, 0.4, 1.0) * exp(-abs(0.419 - x) * 28.0) * (0.023 + 0.05 * grime);
    steel += ICE * line(y - 0.048, 0.001) * bow * 0.093;
    // Port holes: sparse lit cells, soft-edged instead of hard 2-px blocks.
    let pr = x * 105.0;
    let ports = step(0.45, grain(vec2f(floor(pr), 0.0)))
        * band(fract(pr) - 0.5, 0.08, wx * 105.0 * 0.6) * band(y + 0.018, 0.0011, seamW);
    let bridgeRow = band(y - 0.118, 0.0016, seamW)
        * (1.0 - smoothstep(0.019, 0.026, abs(x - 0.31))) * bridge;
    steel += vec3f(1.0, 0.54, 0.22) * (0.13 * ports + 0.5 * bridgeRow);
    steel += ICE * line(y + 0.048, 0.00086) * (0.045 + 0.9 * ribs);
    let backlight = halo(v - vec2f(0.0, 0.084), vec2f(0.36, 0.052))
        * (1.0 - smoothstep(0.42, 0.55, abs(x))) * (1.0 - smoothstep(0.125, 0.21, abs(y)));
    var rgb = mix(background + ICE * 0.012 * backlight, steel, hull);
    // Ion exhaust: a thin jet that widens and fades downstream. Constant
    // anisotropic halos read as straight bars; here the vertical width grows
    // with the distance from the nozzle while the axial intensity decays.
    let exhaust = vec2f(x - 0.455, abs(y) - 0.039);
    // Everything downstream-masked: an unmasked thin core drew a bright line
    // along the whole drive centreline, upstream through the hull too.
    let downstream = smoothstep(-0.002, 0.010, exhaust.x);
    let tail = max(exhaust.x, 0.0);
    let jet = exp(-tail * 13.0) * exp(-abs(exhaust.y) / (0.0016 + 0.085 * tail)) * downstream;
    let core = exp(-tail * 40.0) * exp(-abs(exhaust.y) / 0.005) * downstream;
    let mouth = halo(exhaust, vec2f(0.006, 0.014)) * smoothstep(0.006, -0.004, exhaust.x);
    let turbulence = cloud(vec2f(exhaust.x * 38.0 - scene.time * 11.0, exhaust.y * 130.0));
    rgb += vec3f(0.19, 0.57, 1.0) * (jet * (0.30 + 0.18 * turbulence) + 1.1 * core + 0.5 * mouth);
    rgb += ROSE * (halo(v - vec2f(0.327, 0.167), vec2f(0.0024)) + halo(v + vec2f(0.453, 0.013), vec2f(0.003)));
    return rgb;
}

fn outside(p: vec2f) -> vec3f {
    let star = noise(floor(p * 467.0));
    let flare = max(0.0, 1.0 - length(fract(p * 467.0) - 0.5) * 2.0);
    let dust = cloud(p * 4.0 + 49.0);
    var sky = vec3f(0.00045, 0.0011, 0.004) + ICE * (0.008 * dust * dust + step(0.996, star.r) * flare * star.g);
    // A planet, seen through the open axial port. Keep the night side dark.
    let sphere = (p - vec2f(-0.12, 0.26)) / 0.179;
    let radius = length(sphere);
    let limb = max(0.0, dot(sphere, vec2f(0.67, 0.74)));
    let z = sqrt(max(0.0, 1.0 - radius * radius));
    let light = max(0.0, limb - 0.97 * z);
    let clouds = cloud(sphere * vec2f(5.0, 10.0) + vec2f(z * 3.0, scene.time * 0.008));
    let blue = vec3f(0.13, 0.48, 1.0);
    let storms = cloud(sphere * vec2f(23.0, 53.0) + vec2f(z * 17.0, 3.4 * clouds + scene.time * 0.02));
    let vapour = smoothstep(0.37, 0.68, 0.62 * clouds + 0.38 * storms);
    let planet = vec3f(0.0007, 0.0016, 0.004) + (blue * 0.25 + ICE * vapour * 0.56) * light * light;
    sky = mix(planet, sky, smoothstep(0.991, 1.005, radius));
    return sky + blue * pow(limb / max(1.0, radius), 3.0) * (0.63 * exp(-abs(radius - 1.0) * 84.0)
        + 0.117 * exp(-abs(radius - 1.0) * 7.0));
}

fn habitat(p: vec2f, sky: vec3f) -> vec3f {
    let q = (p - vec2f(0.0, 0.308)) / vec2f(0.653, 0.342);
    let r = length(q);
    let a = atan2(q.y, q.x) / 6.2831853 + 0.5;
    let lane = (r - 1.0) * 0.342;
    let nav = vec2f((fract(a * 54.0) - 0.5) * 0.052, lane - 0.004);
    let markers = halo(nav, vec2f(0.0011)) + 0.051 * halo(nav, vec2f(0.005));
    // The barely visible arc of seemingly unrelated lights in the first shot
    // is the same navigation lane the viewer will eventually drive onto.
    let visible = smoothstep(0.42, 0.85, grain(vec2f(floor(a * 18.0), 57.0)));
    let clue = ICE * markers * 0.084 * visible * smoothstep(0.0, 7.0, scene.journey);
    if reveal() == 0.0 { return sky + clue; }
    var rgb = outside(p);
    // Districts grow toward the axis. Behind the near towers another, more
    // distant tier of buildings follows the same curvature through the haze.
    let section = floor(a * 384.0);
    let district = grain(vec2f(floor(a * 48.0), 9.0));
    let elevation = 0.009 + sq(grain(vec2f(section, 18.0))) * (0.031 + 0.052 * district);
    let distant = 0.018 + sq(grain(vec2f(floor(a * 716.0), 40.0))) * 0.058;
    let rimHaze = exp(-abs(lane + 0.016) * 25.0);
    let distantLit = step(0.93, grain(floor(vec2f(a * 2100.0, r * 222.0))));
    rgb += vec3f(0.013, 0.029, 0.089) * rimHaze;
    rgb = mix(rgb, ICE * (0.013 + 0.042 * distantLit), smoothstep(-0.001, 0.001, lane + distant)
        * (1.0 - smoothstep(-0.015, 0.0, lane)));
    let panel = noise(floor(vec2f(a * 912.0, r * 95.0)));
    let rib = 1.0 - smoothstep(0.015, 0.053, abs(fract(a * 78.0) - 0.5));
    let segment = fract(a * 78.0);
    let brace = line(lane - 0.054 - 0.061 * abs(segment - 0.5), 0.0011);
    let backing = 0.059 + 0.028 * max(rib, brace);
    let cover = smoothstep(-0.001, 0.001, lane + elevation) * (1.0 - smoothstep(backing, backing + 0.001, lane));
    let girders = line(lane - 0.051, 0.002) + line(lane - 0.027, 0.001) + line(lane - 0.087, 0.002);
    let lamps = grain(floor(vec2f(a * 1550.0, r * 172.0)));
    let windows = step(0.88, lamps) * (1.0 - smoothstep(-0.004, 0.0, lane));
    let districtLight = mix(vec3f(0.16, 0.66, 1.0), vec3f(1.0, 0.34, 0.12), step(0.8, district));
    let trim = line(fract(a * 384.0) - 0.28, 0.079) * step(0.82, grain(vec2f(section, 11.0)));
    var structure = ICE * (0.002 + 0.014 * panel.r * panel.r + rib * 0.032 + 0.023 * brace);
    structure += districtLight * (0.24 * windows + 0.088 * trim + 0.008 * rimHaze);
    structure += ROSE * line(lane + elevation, 0.0008) * trim;
    structure += ROSE * (0.68 * line(lane, 0.0013) + 0.18 * exp(-abs(lane) * 163.0));
    structure += vec3f(1.0, 0.48, 0.22) * line(lane - 0.032, 0.001) * panel.g * 0.35;
    rgb = mix(rgb, structure, cover);
    rgb = mix(rgb, ICE * (0.02 + 0.047 * panel.y), girders * 0.85);
    let shuttle = vec2f((fract(a * 11.0 - scene.time * 0.009) - 0.5) * 0.29, lane - 0.021);
    rgb += ICE * halo(shuttle, vec2f(0.0042, 0.001)) * 0.85;
    return mix(sky + clue, rgb + ICE * markers * 1.66, reveal());
}

fn journeySky(p: vec2f, city: vec4f, sky: vec3f) -> vec3f {
    let t = scene.journey;
    // Keep the whole chain branch-free: freighter uses fwidth, and WGSL
    // allows derivative builtins only in statically uniform control flow.
    // freighter() early-returns the background outside its window anyway.
    var rgb = sky;
    let open = step(0.0, t) * smoothstep(0.0, 0.133, p.y) * smoothstep(0.04, 0.86, city.a + reveal() * 0.66);
    rgb = mix(rgb, habitat(p, sky), open);
    let ship = mix(rgb, freighter(p, rgb), smoothstep(0.03, 0.22, city.a));
    return mix(rgb, ship, step(abs(t - 36.0), 17.0));
}
