
@group(0) @binding(3) var skyline: texture_2d<f32>;

fn architecture(p: vec2f) -> vec4f {
    let uv = 0.5 + (p - cityCenter()) * vec2f(1.0, -1.0) / scene.citySpan;
    let inset = 0.5 / scene.viewport;
    return textureSampleLevel(skyline, linearSampler, clamp(uv, inset, 1.0 - inset), 0.0);
}

fn beacon(p: vec2f, reflected: bool) -> vec3f {
    let light = vec2f(select(scene.beacons.x, scene.beacons.y, p.x > 0.0),
                      select(scene.beacons.z, scene.beacons.w, reflected));
    let d = p - light;
    let pulse = pow(max(0.0, cos(scene.time * 2.43)), 6.0);
    let spot = 2.6 * halo(d, vec2f(0.00155)) + 0.14 * halo(d, vec2f(0.006));
    return vec3f(1.0, 0.014, 0.082) * spot * (0.65 + 1.8 * pulse);
}

fn air(p: vec2f, city: vec4f, reflected: bool) -> vec3f {
    let t = scene.time;
    let wind = vec2f(t * 0.041, t * 0.009);
    let cloudbank = cloud(p * vec2f(6.0, 11.0) - wind + 19.0);
    let mist = cloud(p * vec2f(16.0, 33.0) + wind * 1.7 + cloudbank * 2.2);
    let fog = 0.18 + cloudbank * 0.91 + mist * 0.5;
    let y = max(p.y, 0.0);
    let low = exp(-y * 13.0);
    let trans = city.a;
    // Low banks of vapour drift in front of the distant blocks but break
    // around the near pylons. Keep the centre clear of silhouettes.
    let tendrils = cloud(p * vec2f(35.0, 57.0) - 2.7 * wind + mist * 3.2);
    let steam = smoothstep(0.41, 0.76, 0.48 * mist + 0.25 * tendrils + 0.27 * cloudbank);
    let density = min(0.96, (0.09 + 0.89 * trans) * low * (0.62 + steam * 1.34));
    let haze = vec3f(0.036, 0.059, 0.103) * (0.76 + 0.62 * steam);
    let sky = mix(vec3f(0.00007, 0.00045, 0.0021), vec3f(0.022, 0.043, 0.072), exp(-y * 5.6));
    let background = sky * (0.49 + cloudbank * 0.98) * smoothstep(0.93, 1.0, trans);
    var rgb = mix((city.rgb + background) * (0.78 + cloudbank * 0.41), haze, density);
    let industrial = halo(vec2f(abs(p.x) - 0.382, y - 0.056), vec2f(0.105, 0.048));
    rgb += vec3f(0.012, 0.032, 0.064) * industrial * (0.13 + steam) * trans;
    let lightSpace = p - vec2f(roadAxis(0.0), 0.0);
    let glow = halo(lightSpace, vec2f(0.203, 0.079)) * (0.43 + 0.57 * trans);
    rgb += vec3f(0.129, 0.018, 0.078) * glow * fog;
    rgb += vec3f(0.002, 0.011, 0.022) * trans * mist * exp(-y * 4.3);
    let light = 1.0 + 0.11 * scene.swell + 0.12 * scene.kick;
    let diffusion = halo(lightSpace, vec2f(0.089, 0.026)) * 1.28 * fog;
    let source = halo(lightSpace, vec2f(0.049, 0.005)) * 2.71;
    rgb += ROSE * light * (diffusion + source + 0.24 * halo(lightSpace, vec2f(0.206, 0.007)));
    rgb += vec3f(1.0, 0.46, 0.62) * light * 1.7 * halo(lightSpace, vec2f(0.047, 0.0014));
    return journeySky(p, city, rgb + beacon(p, reflected));
}

// A rain impact propagates across the road in ground coordinates, not screen
// coordinates. The ring fits inside its cell before the next droplet arrives.
fn ripple(q: vec2f, t: f32) -> vec2f {
    let r = noise(floor(q));
    let age = fract(t * (0.66 + r.w * 0.54) + r.z);
    let delta = fract(q) - (0.33 + 0.34 * r.xy);
    let radius = length(delta);
    let front = radius - age * 0.32;
    let amplitude = sin(front * 146.0) * exp(-abs(front) * 29.0) * (1.0 - age);
    return delta * amplitude / max(radius, 0.001);
}

fn pavement(p: vec2f) -> vec3f {
    // Intersect the eye ray with the deck, then perturb the reflected ray
    // by the slopes of the water film, aggregate and expanding impact rings.
    let d = max(-p.y, 0.0001);
    let axis = roadAxis(p.y);
    let q = vec2f(p.x - axis, scene.focal) * (scene.eye / d) + vec2f(0.0, scene.travel);
    let t = scene.time;
    let ground = cloud(q * vec2f(0.83, 1.26));
    let aggregate = cloud(q * vec2f(4.7, 5.3) + ground * 1.64);
    let grainSize = noise(q * vec2f(19.0, 27.0));
    let near = smoothstep(0.025, 0.19, d);
    let detail = smoothstep(0.06, 0.28, d) * min(1.0, scene.viewport.y / 900.0);
    let height = 0.67 * ground + 0.33 * aggregate + (grainSize.r - 0.5) * 0.058;
    let film = smoothstep(0.401, 0.486, height);
    let waterEdge = 1.0 - smoothstep(0.003, 0.017, abs(height - 0.448));
    let ring = ripple(q * 2.0, t) + ripple(q * 3.4 + 39.7, t * 1.28) * 0.6;
    let wind = noise(q * vec2f(3.2, 14.5) + vec2f(t * 0.33, t * 0.48)).xy - 0.5;
    let grit = grainSize.zw - 0.5;
    let roughness = (1.0 - film * 0.91) * near;
    let slope = wind * 0.26 + grit * (0.11 + roughness * 1.14) + ring * (0.25 + 0.51 * film);
    let reflected = vec2f(p.x, d) + slope * vec2f(0.035, 0.156) * sqrt(d);
    let radius = (0.001 + 0.012 * roughness) * near;
    let spread = vec2f(radius * 0.6, radius * 2.0);
    let center = vec2f(reflected.x, max(0.0, reflected.y));
    // The lower half contains the independently projected mirrored geometry.
    let uv = vec2f(center.x, -center.y);
    let mirror = architecture(uv) * 0.55 + 0.225 * (architecture(uv + spread) + architecture(uv - spread));
    let wet = 0.19 + 0.81 * film;
    let fresnel = 0.12 + 0.84 * pow(1.0 - d, 3.65);
    var rgb = air(center, mirror, true) * fresnel * mix(0.92, wet, near);
    let chips = noise(q * vec2f(76.0, 131.0));
    let gritLight = sq(grainSize.y) * (0.4 + chips.x);
    rgb += vec3f(0.0013, 0.003, 0.006) * (ground + gritLight * (1.0 - film));
    // Break the reflected strips into long highlights on the crests. The
    // peaks stay aligned with the actual buildings as the camera moves.
    let sheen = max(0.0, 0.42 + slope.y + 0.6 * (chips.r - 0.5));
    let glints = exp(-abs(p.x - axis) * 17.0);
    let sparkle = pow(chips.x, 6.0) * (0.15 + abs(ring.y));
    let flecks = sparkle + waterEdge * sheen * 0.27 + abs(ring.y) * film * 0.23;
    rgb += (ICE * 0.059 + ROSE * 0.61 * glints + mirror.rgb * 0.32) * flecks * detail;
    rgb *= 1.0 - detail * (1.0 - chips.g) * (0.64 - film * 0.35);

    // Slab joints collect water; a narrow highlight catches the raised lip.
    let seams = abs(fract(q / vec2f(2.65, 2.04) + vec2f(0.5, 0.21)) - 0.5);
    let joint = min(seams.x, seams.y) + (grainSize.r - 0.5) * 0.003;
    let fracture = abs(fract(q.x * 0.43 + q.y * 0.18 + aggregate * 0.19 + ground * 0.38) - 0.5);
    let broken = smoothstep(0.42, 0.68, ground) * (1.0 - smoothstep(0.0, 0.006, fracture));
    rgb *= 1.0 - 0.79 * max(1.0 - smoothstep(0.001, 0.006, joint), broken) * near;
    rgb += ICE * line(joint - 0.006, 0.0014) * near * 0.018 * gritLight;
    let radiance = 1.0 + 0.26 * scene.kick + 0.09 * scene.swell;
    let strip = max(d * 0.047, 0.00069);
    let offset = abs(p.x - axis) + 0.0008 * near * grit.x;
    let bloom = exp(-offset / (0.003 + d * 0.037));
    let wash = exp(-offset / (0.068 + d * 0.31)) * (0.056 + 0.35 * exp(-d * 17.0));
    let scatter = mix(1.0, 0.18 + 1.47 * sq(chips.y), near);
    rgb += vec3f(1.0, 0.014, 0.125) * radiance * (1.58 * bloom + wash * mix(1.0, wet, near)) * scatter;
    let joints = 1.0 - 0.7 * near * (1.0 - smoothstep(0.0, 0.0024, seams.y));
    rgb += radiance * line(offset, strip) * vec3f(14.0, 0.77, 1.39) * joints * (1.0 + near * grit.y * 0.75);
    return rgb;
}

fn railing(p: vec2f, rgb: vec3f) -> vec3f {
    let x = abs(p.x - roadAxis(p.y));
    let upper = 0.0057 * x;
    let lower = -0.065 * x;
    let mask = smoothstep(0.08, 0.49, x) * line(p.y - (upper + lower) * 0.5, (upper - lower) * 0.5);
    let rim = line(p.y - upper + 0.001, 0.0013) + line(p.y + x * 0.017, 0.0006);
    let lip = line(p.y - lower, 0.0013) + line(p.y - lower * 0.86, 0.00045);
    let segment = fract(1.95 / max(0.05, x) + scene.travel * 0.13);
    let panel = 0.52 + 0.48 * smoothstep(0.0, 0.038, segment);
    let marker = line(p.y + x * 0.026, 0.0011) * line(segment - 0.25, 0.009);
    let recessed = line(segment - 0.5, 0.413) * line(p.y + 0.033 * x, x * 0.012);
    let wall = (vec3f(0.0011, 0.0018, 0.0045) * (1.0 - 0.73 * recessed)
        + ICE * (0.015 * rim + 0.012 * lip) + ROSE * exp(-x * 9.0) * (0.076 + 0.38 * lip)) * panel
        + ICE * marker * (0.053 + 0.26 * smoothstep(0.0, 3.0, scene.journey));
    return mix(rgb, wall, mask);
}

fn rainfall(p: vec2f, rate: f32, t: f32) -> f32 {
    let grid = vec2f(p.x + p.y * 0.073, p.y) * vec2f(rate, rate * 0.052);
    let v = grid.y + t * (7.0 + 6.0 * grain(vec2f(floor(grid.x), rate)));
    let seed = noise(vec2f(floor(grid.x), floor(v)));
    let dist = abs(fract(grid.x) - seed.y);
    let streak = 1.0 - smoothstep(0.0, 0.185, abs(fract(v) - 0.5));
    return step(0.937, seed.z) * streak * (1.0 - smoothstep(0.0, 0.154, dist)) * seed.x;
}

@fragment fn main(@builtin(position) pixel: vec4f) -> @location(0) vec4f {
    let p = deckSpace(projection(pixel.xy));
    var rgb: vec3f;
    if p.y >= 0.0 {
        rgb = air(p, architecture(p), false);
    } else {
        rgb = pavement(p);
    }
    rgb = railing(p, rgb);
    let rain = rainfall(p, 229.0, scene.time) + 0.62 * rainfall(p, 381.0, scene.time * 1.44);
    let shower = 0.81 + 0.32 * sin(scene.time * 0.077) + 0.14 * scene.swell;
    rgb += rain * shower * (ICE * 0.013 + ROSE * 0.134 * halo(p, vec2f(0.21, 0.18)));
    let vignette = dot(p * vec2f(0.92, 0.73), p * vec2f(0.92, 0.73));
    rgb *= exp(-vignette * 1.15);
    let balance = mix(vec3f(0.85, 1.045, 1.115), vec3f(1.085, 1.0, 1.04), smoothstep(0.022, 0.14, rgb.r));
    let display = sqrt(rgb / (1.0 + rgb)) * balance;
    let dither = (grain(pixel.xy) - 0.5) * (1.55 / 255.0);
    return vec4f(display + dither, 1.0);
}
