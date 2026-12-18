
// Each instance is a closed cuboid. Face coordinates interpolate in perspective
// so windows, panel seams and service lights stay fixed to the walls.
struct Wall {
    @builtin(position) position: vec4f,
    @location(0) uv: vec2f,
    @location(1) @interpolate(flat) extent: vec2f,
    @location(2) @interpolate(flat) material: vec4f, // kind, seed, neon, exposure
}

const CORNER = array<vec2f, 6>(
    vec2f(-1, -1), vec2f(1, -1), vec2f(1, 1),
    vec2f(-1, -1), vec2f(1, 1), vec2f(-1, 1));

@vertex fn building(@builtin(vertex_index) i: u32,
                    @location(0) base: vec4f,
                    @location(1) size: vec4f,
                    @location(2) pose: vec4f) -> Wall {
    // Reflect world Y, not the finished pixels. Reverse the winding for the
    // reflected copy so back-face culling works on both sides of the deck.
    let mirror = select(1.0, -1.0, i >= 36u);
    let face = (i / 6u) % 6u;
    let p = CORNER[i % 6u] * vec2f(mirror, 1.0);
    let side = select(-1.0, 1.0, (face & 1u) != 0u);
    var corner = vec3f(-side * p.x, p.y, side);
    var normal = vec3f(0.0, 0.0, side);
    var extent = size.xy;
    if face >= 4u {
        corner = vec3f(p.x, side, side * p.y);
        normal = vec3f(0.0, side, 0.0);
        extent = size.xz;
    } else if face >= 2u {
        corner = vec3f(side, p.y, side * p.x);
        normal = vec3f(side, 0.0, 0.0);
        extent = size.zy;
    }
    let rotation = mat2x2f(pose.xy, vec2f(-pose.y, pose.x));
    let xz = base.xz + rotation * (corner.xz * size.xz * 0.5) - scene.cameraXZ;
    let y = mirror * (base.y + (corner.y + 1.0) * 0.5 * size.y) - scene.eye;
    let direction = rotation * normal.xz;
    let exposure = 0.43 + 0.58 * max(0.0, dot(direction, vec2f(0.38, -0.925)));
    // Positive Z points forward. Clip depth is 1 - near/Z after division.
    let clip = 2.0 * (scene.focal * vec2f(xz.x, y) - cityCenter() * xz.y) / scene.citySpan;
    var out: Wall;
    out.position = vec4f(clip, xz.y - 1.0, xz.y);
    out.uv = p * 0.5 + 0.5;
    out.extent = extent;
    out.material = vec4f(select(base.w, 1.0, face >= 4u), size.w, pose.z, exposure);
    return out;
}

const CYAN = vec3f(0.19, 0.63, 1.0);
const AMBER = vec3f(1.0, 0.49, 0.20);

fn facade(uv: vec2f, metres: vec2f, pixel: vec2f, seed: f32, neon: f32, depth: f32) -> vec3f {
    let pitch = vec2f(0.96, 1.6) * (0.9 + 0.19 * seed);
    let grid = metres / pitch;
    let cell = floor(grid) + floor(vec2f(seed * 719.0, seed * 341.0));
    let aperture = abs(fract(grid) - 0.5);
    let floorLight = grain(vec2f(cell.y, seed * 117.0));
    let suite = grain(floor(cell / vec2f(3.0, 5.0)));
    let window = grain(cell);
    let lit = max(0.0, window + 0.37 * floorLight + 0.32 * suite - 1.115);
    let tint = mix(mix(CYAN, ICE, floorLight), AMBER, step(0.91, suite));
    let glass = (1.0 - smoothstep(0.23, 0.49, aperture.x)) * (1.0 - smoothstep(0.09, 0.39, aperture.y));
    let panel = 0.53 + 0.28 * suite + 0.19 * floorLight - 0.19 * smoothstep(0.28, 0.49, aperture.x);
    let curtain = step(0.73, floorLight) * step(0.51, seed) * (1.0 - smoothstep(0.06, 0.25, aperture.y));
    let strip = (curtain * 0.055 + 0.11 * step(0.94, fract((cell.y + 3.0) / 17.0))) * (0.16 + window);
    // Fade unresolved rooms toward their mean rather than flashing as they move.
    let detail = 1.0 - smoothstep(0.47, 1.7, max(pixel.x, pixel.y) / pitch.y);
    let lights = mix(0.004, sq(lit) * (glass * 2.62 + 0.062) + strip, detail);
    let edge = min(uv.x, 1.0 - uv.x);
    var rgb = vec3f(0.39, 0.62, 1.0) * ((0.004 + 0.028 * depth + 0.005 * seed) * panel
        + 0.018 * exp(-edge * 51.0) + 0.003 * sq(2.0 * edge));
    rgb += tint * lights * (1.0 - 0.86 * depth);
    let dx = abs(uv.x - 0.5 - sign(neon) * 0.365);
    let band = smoothstep(0.1, 0.38, uv.y) * (1.0 - smoothstep(0.89, 0.94, uv.y));
    let slit = (1.0 - smoothstep(0.009, 0.048, dx)) * (0.38 + 0.62 * step(0.095, fract(metres.y * 0.17)));
    let spill = 0.18 * exp(-dx * 14.0) + 0.029 * exp(-dx * 2.5);
    return rgb + select(ROSE, CYAN, seed > 0.88) * abs(neon) * band * (slit + spill) * 2.7;
}

fn pylon(uv: vec2f, metres: vec2f, side: f32) -> vec3f {
    let x = (uv.x - 0.5) * side;
    let panel = grain(floor(metres * vec2f(3.0, 0.1)));
    let seam = abs(fract(metres.y * 0.05) - 0.5);
    let edge = exp(-abs(x - 0.37) * 82.0) + exp(-abs(x + 0.48) * 104.0);
    var rgb = vec3f(0.00028, 0.00084, 0.0025) + ICE * (0.0009 * panel + edge * 0.009 + 0.0034 * exp(-uv.y * 7.0));
    rgb *= 0.29 + 0.71 * smoothstep(0.0, 0.013, seam);
    rgb += ROSE * exp(-abs(x + 0.42) * 76.0) * (0.004 + 0.19 * step(abs(uv.y - 0.2), 0.031));
    rgb += CYAN * exp(-abs(x - 0.26) * 72.0) * (0.29 * step(seam, 0.018) + 0.14 * step(abs(uv.y - 0.2), 0.016));
    return rgb;
}

@fragment fn main(wall: Wall) -> @location(0) vec4f {
    let metres = wall.uv * wall.extent;
    let pixel = fwidth(metres);
    let kind = wall.material.x;
    let seed = wall.material.y;
    // Alpha carries atmospheric distance only. Occlusion uses the depth buffer.
    let depth = clamp((1.0 / wall.position.w - 145.0) / 1060.0, 0.018, 0.93);
    var rgb: vec3f;
    if kind == 0.0 {
        rgb = facade(wall.uv, metres, pixel, seed, wall.material.z, depth);
    } else if kind == 3.0 {
        rgb = pylon(wall.uv, metres, seed);
    } else if kind == 2.0 {
        let lamp = grain(vec2f(floor(metres.x * 1.4), seed));
        let strip = 1.0 - smoothstep(0.055, 0.19, abs(wall.uv.y - 0.73));
        let truss = abs(abs(fract(metres.x * 0.33) - 0.5) * 1.36 - wall.uv.y);
        rgb = ICE * (0.006 + 0.014 * step(truss, 0.07)) + CYAN * strip * (0.025 + 0.17 * lamp);
    } else {
        rgb = ICE * (0.005 + 0.005 * grain(floor(metres)));
        rgb += ROSE * step(0.95, wall.uv.y) * step(wall.extent.x, 0.5) * 1.8;
    }
    return vec4f(rgb * wall.material.w, depth);
}
