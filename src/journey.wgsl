
fn reveal() -> f32 { return smoothstep(57.0, 74.0, scene.journey); }
fn deckSpace(p: vec2f) -> vec2f {
    let angle = scene.bank * 0.18;
    let c = cos(angle);
    let s = sin(angle);
    return mat2x2f(c, -s, s, c) * p;
}
fn roadAxis(y: f32) -> f32 {
    return 0.282 * scene.bank * exp(min(y, 0.0) * 13.0);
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
    if scene.journey < 0.0 { return sky; }
    let open = smoothstep(0.0, 0.133, p.y) * smoothstep(0.04, 0.86, city.a + reveal() * 0.66);
    return mix(sky, habitat(p, sky), open);
}
