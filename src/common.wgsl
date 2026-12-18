struct Scene {
    viewport: vec2f,
    origin: vec2f,
    focal: f32,
    eye: f32,
    cameraXZ: vec2f,
    time: f32,
    kick: f32,
    swell: f32,
    journey: f32,
    citySpan: vec2f,
    travel: f32,
    bank: f32,
    beacons: vec4f,
}
@group(0) @binding(0) var<uniform> scene: Scene;
@group(0) @binding(1) var linearSampler: sampler;
@group(0) @binding(2) var field: texture_2d<f32>;

@vertex fn triangle(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    return vec4f(vec2f(f32((i << 1u) & 2u), f32(i & 2u)) * 2.0 - 1.0, 0.0, 1.0);
}

// Centre of the unbanked city render target in deck coordinates.
fn cityCenter() -> vec2f {
    return (0.5 - scene.origin) * vec2f(scene.viewport.x / scene.viewport.y, 1.0);
}

// Positive Z points forward. Clip depth is 1 - near/Z after division.
// Reflect in world space before subtracting eye height, not in image space.
fn worldClip(world: vec3f, mirror: f32) -> vec4f {
    let xz = world.xz - scene.cameraXZ;
    let y = world.y * mirror - scene.eye;
    let clip = 2.0 * (scene.focal * vec2f(xz.x, y) - cityCenter() * xz.y) / scene.citySpan;
    return vec4f(clip, xz.y - 1.0, xz.y);
}

// The atmosphere pass uses the same distance scale for all opaque geometry.
fn atmosphereDistance(inverseZ: f32) -> f32 {
    return clamp((1.0 / inverseZ - 145.0) / 1060.0, 0.018, 0.93);
}

fn projection(pixel: vec2f) -> vec2f {
    let origin = scene.viewport * vec2f(scene.origin.x, 1.0 - scene.origin.y);
    return (pixel - origin) * vec2f(1.0, -1.0) / scene.viewport.y;
}

fn grain(p: vec2f) -> f32 {
    let q = fract(vec3f(p.xyx) * vec3f(0.1031, 0.1030, 0.0973));
    let r = q + dot(q, q.yzx + 33.33);
    return fract((r.x + r.y) * r.z);
}

fn noise(p: vec2f) -> vec4f {
    return textureSampleLevel(field, linearSampler, (p + 0.5) / 256.0, 0.0);
}

fn cloud(p: vec2f) -> f32 {
    let m = mat2x2f(1.67, 1.31, -1.31, 1.67);
    let q = m * p;
    let r = m * q;
    return dot(vec4f(noise(p).x, noise(q).y, noise(r).z, noise(m * r).w),
               vec4f(0.5, 0.27, 0.15, 0.08));
}

fn sq(x: f32) -> f32 { return x * x; }
fn halo(p: vec2f, radii: vec2f) -> f32 { return exp(-length(p / radii)); }
fn line(d: f32, radius: f32) -> f32 {
    let px = 0.6 / scene.viewport.y;
    return 1.0 - smoothstep(radius - px, radius + px, abs(d));
}

const ROSE = vec3f(1.0, 0.066, 0.265);
const ICE = vec3f(0.53, 0.68, 1.0);
