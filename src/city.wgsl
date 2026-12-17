
// Cached radiance in RGB, distance through the atmosphere in A. Dimensions
// are in viewport heights so resizing never stretches an individual tower.
const CYAN = vec3f(0.19, 0.63, 1.0);
const LILAC = vec3f(0.64, 0.33, 1.0);
const AMBER = vec3f(1.0, 0.49, 0.20);

fn coverage(distance: f32) -> f32 {
    return 1.0 - smoothstep(-0.74, 0.74, distance * scene.viewport.y);
}

// A building has two visible faces. Floors wrap around the corner; adjacent
// rooms share an occupancy level and colour temperature, not a random pixel.
fn facade(p: vec2f, width: f32, height: f32, seed: f32, depth: f32, base: vec4f) -> vec4f {
    let x = p.x / width;
    let y = p.y / height;
    let profile = fract(seed * 7.31);
    let setback = select(0.0, 0.115, y > 0.84 && profile > 0.68);
    let shoulder = max(0.0, abs(x) - 0.27) * select(0.0, 0.34, profile < 0.35);
    let roof = height - width * (shoulder + 0.08 * abs(x + 0.17));
    let d = max(abs(p.x) - (0.5 - setback) * width, p.y - roof);
    if d > 0.0015 { return base; }
    let corner = (0.11 + 0.17 * seed) * sign(seed - 0.47);
    let side = step(0.0, (x - corner) * sign(corner));
    let face = (x - corner) * (1.0 + side * 0.62);
    let pitch = 203.0 + 181.0 * depth + seed * 36.0;
    let grid = vec2f(face * width * pitch * 1.45, (p.y + abs(face) * width * 0.064) * pitch);
    let cell = floor(grid) + vec2f(floor(seed * 719.0), floor(seed * 341.0));
    let aperture = abs(fract(grid) - 0.5);
    let floorLight = grain(vec2f(cell.y, seed * 117.0));
    let suite = grain(floor(cell / vec2f(3.0, 5.0)));
    let window = grain(cell);
    let glass = (1.0 - smoothstep(0.23, 0.5, aperture.x)) * (1.0 - smoothstep(0.09, 0.39, aperture.y));
    let lit = max(0.0, window + 0.37 * floorLight + 0.32 * suite - 1.115);
    let tint = mix(mix(CYAN, ICE, floorLight), AMBER, step(0.91, suite));
    let mullion = smoothstep(0.28, 0.49, aperture.x);
    let panel = 0.53 + 0.28 * suite + 0.19 * floorLight - 0.19 * mullion;
    let ambient = 0.004 + 0.028 * depth + 0.005 * seed;
    let reflection = 0.005 * sq(1.0 - abs(x * 2.0)) + line((x - corner) * width, 0.00055) * 0.009;
    var rgb = vec3f(0.39, 0.62, 1.0) * (ambient * panel + reflection) * (1.0 - 0.48 * side);
    let curtain = step(0.73, floorLight) * step(0.51, seed) * (1.0 - smoothstep(0.06, 0.25, aperture.y));
    let service = step(0.94, fract((cell.y + 3.0) / 17.0)) * step(0.36, profile);
    let strip = (curtain * 0.055 + service * 0.11) * (0.16 + window) * (1.0 - 0.64 * mullion);
    let attenuation = (1.0 - 0.86 * depth) * (1.0 - 0.48 * side);
    rgb += tint * (sq(lit) * (glass * 2.62 + 0.062) + strip) * attenuation;
    return mix(base, vec4f(rgb, 0.25 + 0.68 * depth), coverage(d));
}

fn district(p: vec2f, spacing: f32, maxHeight: f32, seed: f32, depth: f32, base: vec4f) -> vec4f {
    if p.y > maxHeight + 0.002 { return base; }
    let block = floor(p.x / spacing + seed);
    let r = noise(vec2f(block, floor(seed * 31.0)));
    let gap = smoothstep(0.015, 0.16, abs(p.x));
    let h = maxHeight * (0.16 + 0.84 * r.x * r.x) * (0.24 + 0.76 * gap);
    let width = spacing * (0.34 + r.y * 0.64);
    let x = (fract(p.x / spacing + seed) - 0.5) * spacing;
    return facade(vec2f(x, p.y), width, h, r.z, depth, base);
}

// A lit maintenance deck, visible through the gaps between closer buildings.
fn skyway(p: vec2f, halfSpan: f32, depth: f32, base: vec4f) -> vec4f {
    if abs(p.x) > halfSpan || abs(p.y) > 0.018 { return base; }
    let u = p.x + halfSpan;
    let pier = abs(fract(u * 35.0) - 0.5) / 35.0;
    let deck = max(abs(p.y) - 0.0032, abs(p.x) - halfSpan);
    let truss = line(abs(fract(u * 113.0) - 0.5) * 0.009 - (p.y + 0.0023), 0.00045);
    let lights = step(0.36, grain(vec2f(floor(u * 429.0), depth)));
    let band = line(p.y - 0.0017, 0.00063) * (0.15 + 0.85 * lights);
    let color = ICE * (0.008 + truss * 0.009) + CYAN * band * 0.18;
    let support = max(pier - 0.00094, p.y);
    let shape = coverage(min(deck, support)) * (1.0 - smoothstep(0.009, 0.017, abs(p.y)));
    return mix(base, vec4f(color, depth), shape);
}

fn spire(p: vec2f, w: f32, h: f32, id: f32, neon: f32, base: vec4f) -> vec4f {
    if abs(p.x) > w + 0.052 || p.y > h + 0.049 { return base; }
    let x = p.x / w;
    let mastHeight = select(0.0, 0.009 + 0.024 * fract(id * 15.0), id > 0.54);
    let mastX = p.x + 0.16 * w;
    let antenna = max(abs(mastX) - 0.00055, p.y - h - mastHeight);
    let penthouse = max(abs(mastX) - 0.18 * w, p.y - h - w * 0.15);
    let roof = min(antenna, penthouse);
    let cap = mix(base, vec4f(0.006, 0.009, 0.018, 0.45), coverage(roof));
    var c = facade(p, w, h, id, 0.21, cap);
    let dx = p.x - sign(neon) * w * 0.374;
    let band = smoothstep(0.1, 0.38, p.y / h) * (1.0 - smoothstep(0.89, 0.94, p.y / h));
    let slit = line(dx, 0.00072) * (0.39 + 0.61 * step(0.095, fract(p.y * 63.0)));
    let spill = 0.18 * exp(-abs(dx) * 453.0) + 0.029 * exp(-abs(dx) * 78.0);
    let neonColor = select(ROSE, CYAN, id > 0.88);
    var lights = neonColor * abs(neon) * band * (slit + spill) * 2.7;
    // Cantilevered mechanical floors with a thin strip of recessed lighting.
    let ledge = p.y - h * (0.69 + 0.24 * fract(id * 21.3)) + abs(x + 0.12) * w * 0.12;
    let lip = coverage(max(abs(ledge) - 0.0031, abs(p.x) - w * 0.559));
    let louvres = line(ledge - 0.0019, 0.00058) * (0.32 + 0.68 * step(0.18, fract(p.x * 149.0)));
    c = mix(c, vec4f(0.004, 0.009, 0.017, 0.36), lip * 0.91);
    lights += mix(CYAN, LILAC, id) * lip * louvres * (0.09 + 0.23 * id);
    if id > 0.54 {
        let d = vec2f(mastX, p.y - h - mastHeight);
        lights += ROSE * (halo(d, vec2f(0.00118)) * 1.37 + halo(d, vec2f(0.004)) * 0.047);
    }
    return vec4f(c.rgb + lights, c.a);
}

fn monolith(p: vec2f, base: vec4f) -> vec4f {
    let x = abs(p.x) - 0.497;
    let top = 0.556 - abs(x) * 0.57;
    let shell = max(abs(x) - 0.022, p.y - top);
    let rib = max(abs(x - 0.026) - 0.0024, p.y - 0.536);
    let cover = coverage(min(shell, rib));
    let edge = line(x - 0.016, 0.0012) * 0.0058 + line(x + 0.021, 0.0006) * 0.0046;
    let seam = abs(fract(p.y * 9.0 + 0.13) - 0.5) / 9.0;
    let panel = 0.0015 * step(0.0055, x) + 0.00052 * grain(floor(vec2f(x * 670.0, p.y * 18.0)));
    let foot = exp(-p.y * 13.0);
    var shellColor = vec3f(0.00028, 0.00084, 0.0025) + ICE * (panel + edge + 0.0034 * foot);
    shellColor *= 1.0 - 0.71 * line(seam, 0.00073);
    shellColor += ROSE * line(x + 0.019, 0.00061) * (0.004 + 0.19 * line(p.y - 0.11, 0.018));
    let service = line(x - 0.012, 0.00054) * (line(p.y - 0.113, 0.009) + line(seam - 0.004, 0.0014));
    shellColor += CYAN * service * 0.29;
    shellColor += ICE * line(x + 0.011, 0.0014) * line(p.y - 0.059, 0.033) * 0.023 * step(0.65, fract(p.y * 151.0));
    return mix(base, vec4f(shellColor, 0.018), cover);
}

@fragment fn main(@builtin(position) pixel: vec4f) -> @location(0) vec4f {
    let p = projection(pixel.xy);
    if p.y < -0.003 { return vec4f(0.0); }
    let cloudbank = cloud(p * vec2f(3.2, 5.7) + vec2f(72.0, 3.0));
    let horizon = exp(-max(0.0, p.y) * 5.6);
    let sky = mix(vec3f(0.00007, 0.00045, 0.0021), vec3f(0.022, 0.043, 0.072), horizon);
    var c = vec4f(sky * (0.49 + cloudbank * 0.98), 1.0);
    if p.y < 0.34 {
        c = district(p, 0.018, 0.196, 8.92, 0.96, c);
        c = district(p, 0.032, 0.167, 2.7, 0.81, c);
        c = district(p, 0.046, 0.143, 4.1, 0.62, c);
        c = skyway(p - vec2f(-0.302, 0.087), 0.068, 0.65, c);
        c = skyway(p - vec2f(0.184, 0.117), 0.049, 0.53, c);
        c = spire(p - vec2f(-0.623, 0.0), 0.049, 0.14, 0.61, -0.033, c);
        c = spire(p - vec2f(-0.358, 0.0), 0.045, 0.139, 0.92, -0.079, c);
        c = spire(p - vec2f(-0.253, 0.0), 0.026, 0.191, 0.36, -0.34, c);
        c = spire(p - vec2f(-0.209, 0.0), 0.033, 0.142, 0.18, 0.0, c);
        c = spire(p - vec2f(-0.126, 0.0), 0.021, 0.251, 0.71, 0.035, c);
        c = spire(p - vec2f(-0.161, 0.0), 0.043, 0.191, 0.45, 0.151, c);
        c = spire(p - vec2f(0.146, 0.0), 0.038, 0.225, 0.38, -0.39, c);
        c = spire(p - vec2f(0.227, 0.0), 0.033, 0.169, 0.04, 0.0, c);
        c = spire(p - vec2f(0.254, 0.0), 0.017, 0.174, 0.81, 0.36, c);
        c = spire(p - vec2f(0.404, 0.0), 0.018, 0.132, 0.91, 0.137, c);
        c = spire(p - vec2f(0.584, 0.0), 0.039, 0.116, 0.49, 0.062, c);
        c = district(p, 0.037, 0.104, 6.35, 0.38, c);
        c = district(p, 0.024, 0.078, 9.91, 0.17, c);
        c = skyway(vec2f(abs(p.x) - 0.275, p.y - 0.044), 0.149, 0.29, c);
        c = district(p, 0.054, 0.047, 1.7, 0.09, c);
    }
    return monolith(p, c);
}
