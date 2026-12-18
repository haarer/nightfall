
struct Surface {
    @builtin(position) position: vec4f,
    @location(0) uv: vec2f,
    @location(1) @interpolate(flat) extent: vec2f,
    @location(2) @interpolate(flat) normal: vec3f,
    @location(3) @interpolate(flat) material: vec2f,
    @location(4) eye: vec3f,
}

@vertex fn flight(@builtin(instance_index) instance: u32,
                  @location(0) point: vec4f,
                  @location(1) face: vec4f,
                  @location(2) surface: vec4f) -> Surface {
    // The aft axis runs slightly towards the observer. Flying bow-first along
    // this line exposes the stern as the vessel recedes behind the pylons.
    let aft = normalize(vec2f(1.0, -0.115));
    let heading = mat2x2f(aft, vec2f(-aft.y, aft.x));
    let origin = vec2f(0.0, 465.0) - aft * (45.0 * (scene.journey - 36.0));
    let xz = origin + heading * point.xz;
    let world = vec3f(xz.x, 164.0 + point.y, xz.y);
    let mirror = select(1.0, -1.0, instance == 1u);
    let direction = heading * surface.xz;
    var result: Surface;
    result.position = worldClip(world, mirror);
    result.uv = face.xy;
    result.extent = face.zw;
    result.normal = normalize(vec3f(direction.x, surface.y, direction.y));
    result.material = vec2f(point.w, surface.w);
    result.eye = vec3f(scene.cameraXZ.x, mirror * scene.eye, scene.cameraXZ.y) - world;
    return result;
}

fn band(d: f32, radius: f32, pixel: f32) -> f32 {
    return 1.0 - smoothstep(radius, radius + max(pixel, 0.0001), abs(d));
}

const ION = vec3f(0.12, 0.53, 1.0);
const LAMP = vec3f(1.0, 0.51, 0.21);

@fragment fn hull(s: Surface) -> @location(0) vec4f {
    let kind = s.material.x;
    let seed = s.material.y;
    let uv = s.uv;
    let metres = uv * s.extent;
    let pixel = fwidth(metres);
    let inset = min(uv, 1.0 - uv) * s.extent;
    let rim = max(band(inset.x, 0.15, pixel.x), band(inset.y, 0.15, pixel.y));
    let key = max(0.0, dot(s.normal, vec3f(-0.41, 0.68, -0.61)));
    let grazing = pow(1.0 - min(1.0, abs(dot(s.normal, normalize(s.eye)))), 3.0);
    let grime = cloud(metres * vec2f(0.13, 0.045) + seed * 12.1);
    let grid = metres / vec2f(9.0, 6.0);
    let panel = grain(floor(grid) + vec2f(seed, 1.0));
    let seam = abs(fract(grid + 0.5) - 0.5);
    let join = max(band(seam.x, 0.01, pixel.x / 16.0), band(seam.y, 0.01, pixel.y / 11.0));
    var paint = vec3f(0.007, 0.011, 0.019) * (0.66 + 0.45 * panel) * (1.0 - 0.42 * join);
    var emission = ICE * rim * 0.008;
    if kind == 1.0 {
        // Corrugated cargo doors, corner castings and a recessed lower hatch.
        let hue = grain(vec2f(seed, 2.0));
        paint = vec3f(0.028, 0.036, 0.052);
        paint = mix(paint, vec3f(0.089, 0.022, 0.013), step(0.43, hue));
        paint = mix(paint, vec3f(0.014, 0.060, 0.065), step(0.68, hue));
        paint = mix(paint, vec3f(0.079, 0.048, 0.016), step(0.87, hue));
        let rib = band(fract(metres.x / 2.65) - 0.5, 0.09, pixel.x / 4.0);
        let detail = 1.0 - smoothstep(0.64, 1.8, pixel.x);
        let rust = smoothstep(0.59, 0.85, cloud(metres * vec2f(0.56, 0.17) + seed));
        paint = mix(paint, vec3f(0.045, 0.011, 0.006), rust * 0.65);
        paint *= (0.75 + 0.25 * rib * detail) * (0.62 + 0.38 * uv.y);
        let corner = band(inset.x, 1.1, pixel.x) * band(inset.y, 1.4, pixel.y);
        let hatch = band(uv.x - 0.5, 0.32, 0.022) * band(metres.y - 7.0, 4.0, pixel.y);
        paint *= 1.0 - 0.68 * hatch;
        let bar = band(abs(uv.x - 0.5) - 0.19, 0.009, pixel.x / s.extent.x);
        emission += ICE * (0.043 * corner + 0.023 * hatch * bar + 0.015 * rim);
        emission += ICE * band(uv.x - 0.73, 0.1, 0.02) * band(inset.y - 4.2, 0.41, pixel.y) * 0.078;
        emission += LAMP * step(0.52, grain(vec2f(seed, 8.0))) * hatch
            * band(metres.y - 9.0, 0.72, pixel.y) * band(uv.x - 0.5, 0.11, 0.025) * 0.46;
    } else if kind == 2.0 {
        let window = band(uv.y - 0.55, 0.18, 0.07);
        let pane = floor(metres.x / 3.0);
        paint *= 1.0 - 0.84 * window;
        emission += LAMP * window * (0.07 + 0.53 * grain(vec2f(pane, seed)))
            * band(fract(metres.x / 3.0) - 0.5, 0.31, 0.12);
    } else if kind == 3.0 {
        let fin = band(fract(metres.x / 3.0) - 0.5, 0.12, 0.14);
        paint *= 0.6 + fin * 0.62;
        emission += ION * (0.024 * rim + 0.072 * fin * uv.x);
    } else if kind == 4.0 {
        let r = length(uv * 2.0 - 1.0);
        let throat = select(0.12, 1.8 * exp(-r * r * 2.3) + band(r - 0.82, 0.048, 0.081), s.normal.x > 0.9);
        emission += ION * throat;
    } else {
        let port = band(fract(metres.x * 0.19) - 0.5, 0.09, 0.09);
        let lit = step(0.46, grain(vec2f(floor(metres.x * 0.19), seed)));
        emission += LAMP * port * lit * band(metres.y - 5.0, 0.37, pixel.y) * 0.21;
        emission += ROSE * 0.055 * band(inset.y - 1.4, 0.18, pixel.y);
    }
    let light = vec3f(0.19 + key * 1.23) + ROSE * max(0.0, -s.normal.y) * 0.22;
    let rgb = paint * light * (0.48 + 0.93 * grime) + ICE * grazing * 0.012 + emission;
    return vec4f(rgb, atmosphereDistance(s.position.w));
}

@fragment fn lights(s: Surface) -> @location(0) vec4f {
    if s.material.x == 6.0 {
        let pulse = 0.53 + 0.47 * cos(scene.time * 3.1 + s.material.y);
        return vec4f(ROSE * (1.1 + pulse) * exp(-length(s.uv - 0.5) * 16.0), 0.0);
    }
    let x = s.uv.x;
    let y = abs(s.uv.y - 0.5);
    let flow = cloud(vec2f(x * 12.0 - scene.time * 11.0, y * 31.0 + s.material.y));
    let jet = exp(-x * 4.8 - y / (0.067 + 0.15 * x)) * (0.42 + 0.37 * flow);
    let core = exp(-x * 11.0 - y * 21.0);
    let fade = (1.0 - smoothstep(0.72, 1.0, x)) * (1.0 - smoothstep(0.34, 0.5, y));
    return vec4f((ION * jet + ICE * core) * fade, 0.0);
}
