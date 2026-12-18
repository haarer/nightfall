use wgpu::{self as gpu, util::DeviceExt};

// Metres, +Z down the road. The beacons sit on the front edge of the pylons.
pub const PYLON: [f32; 3] = [91.0, 101.0, 160.0];

// Three vec4 instance attributes: base and material, dimensions and seed,
// rotation in the XZ plane and signed neon intensity (sign selects the edge).
type Block = [[f32; 4]; 3];
const GLASS: f32 = 0.0;
const STEEL: f32 = 1.0;
const DECK: f32 = 2.0;
const PIER: f32 = 3.0;

fn block(base: [f32; 3], size: [f32; 3], material: f32, seed: f32, yaw: f32, neon: f32) -> Block {
    let [x, y, z] = base;
    let [w, h, d] = size;
    [
        [x, y, z, material],
        [w, h, d, seed],
        [yaw.cos(), yaw.sin(), neon, 0.0],
    ]
}

fn district(blocks: &mut Vec<Block>) {
    let [px, py, pz] = PYLON;
    for side in [-1.0, 1.0] {
        blocks.push(block(
            [side * px, 0.0, pz + 3.0],
            [6.4, py, 6.0],
            PIER,
            side,
            0.0,
            0.0,
        ));
        blocks.push(block(
            [side * (px + 3.3), 0.0, pz + 3.0],
            [0.7, py - 4.0, 4.0],
            STEEL,
            side,
            0.0,
            0.0,
        ));
    }

    // Landmarks, with an overhanging service floor and a narrower roof plant.
    // x, z, width, height, yaw, lighting seed, sign strip
    for (x, z, w, h, yaw, seed, neon) in [
        (-308.0, 430.0, 19.0, 69.0, 0.34, 0.61, -0.033),
        (-158.0, 385.0, 17.0, 61.0, -0.18, 0.92, -0.079),
        (-96.0, 330.0, 8.0, 72.0, 0.24, 0.36, -0.34),
        (-85.0, 355.0, 12.0, 57.0, -0.52, 0.18, 0.0),
        (-51.0, 355.0, 7.5, 102.0, 0.32, 0.71, 0.035),
        (-55.0, 298.0, 12.0, 65.0, -0.47, 0.45, 0.151),
        (55.0, 328.0, 12.0, 84.0, 0.46, 0.38, -0.39),
        (99.0, 380.0, 13.0, 74.0, -0.35, 0.04, 0.0),
        (88.0, 302.0, 5.2, 60.0, 0.12, 0.81, 0.36),
        (193.0, 416.0, 8.0, 63.0, 0.67, 0.91, 0.137),
        (245.0, 365.0, 13.0, 49.0, -0.21, 0.49, 0.062),
    ] {
        let d = w * 0.76;
        blocks.push(block([x, 0.0, z], [w, h, d], GLASS, seed, yaw, neon));
        blocks.push(block(
            [x, h * (0.65 + seed * 0.22), z],
            [w + 1.2, 2.0, d + 1.2],
            DECK,
            seed,
            yaw,
            0.0,
        ));
        blocks.push(block(
            [x, h, z],
            [w * 0.65, 2.1, d * 0.65],
            STEEL,
            seed,
            yaw,
            0.0,
        ));
        if seed > 0.54 {
            blocks.push(block(
                [x, h + 2.1, z],
                [0.45, 9.0 * seed, 0.45],
                STEEL,
                seed,
                yaw,
                0.0,
            ));
        }
    }

    for (x, y, z, length) in [
        (-186.0, 54.0, 540.0, 83.0),
        (104.0, 67.0, 490.0, 56.0),
        (-92.0, 16.0, 286.0, 96.0),
        (92.0, 16.0, 286.0, 96.0),
    ] {
        blocks.push(block([x, y, z], [length, 1.9, 3.0], DECK, x, 0.0, 0.0));
        for i in -3..=3 {
            let pier = x + length * i as f32 / 7.0;
            blocks.push(block([pier, 0.0, z], [0.8, y, 1.4], STEEL, x, 0.0, 0.0));
        }
    }

    // Fixed lots, not camera-relative layers. Leave a corridor for the road.
    let mut state = 0x5bc3_7117_u32;
    let mut random = || {
        state = state.wrapping_mul(1664525).wrapping_add(1013904223);
        (state >> 8) as f32 / 16777216.0
    };
    for (z, pitch, max_height) in [
        (205.0, 13.0, 12.0),
        (255.0, 9.0, 24.0),
        (460.0, 21.0, 55.0),
        (615.0, 29.0, 93.0),
        (820.0, 30.0, 145.0),
        (1120.0, 24.0, 220.0),
    ] {
        let lots = (z * 1.9 / pitch) as i32;
        for i in -lots..=lots {
            let x = i as f32 * pitch;
            if x.abs() < 15.0 + pitch * 0.5 {
                continue;
            }
            let z = z + (random() - 0.5) * pitch * 2.0;
            let width = pitch * (0.38 + random() * 0.43);
            let height =
                max_height * (0.16 + 0.84 * random().powi(2)) * (x.abs() * 5.0 / z).min(1.0);
            let yaw = (random() - 0.5) * 1.2;
            let seed = random();
            let depth = width * (0.55 + random() * 0.32);
            blocks.push(block(
                [x, 0.0, z],
                [width, height, depth],
                GLASS,
                seed,
                yaw,
                0.0,
            ));
            if seed > 0.65 {
                blocks.push(block(
                    [x, height, z],
                    [width * 0.68, height * 0.14, depth * 0.72],
                    GLASS,
                    seed,
                    yaw,
                    0.0,
                ));
            }
        }
    }
}

pub const LAYOUT: gpu::VertexBufferLayout<'static> = gpu::VertexBufferLayout {
    array_stride: std::mem::size_of::<Block>() as u64,
    step_mode: gpu::VertexStepMode::Instance,
    attributes: &gpu::vertex_attr_array![0 => Float32x4, 1 => Float32x4, 2 => Float32x4],
};

pub struct Buildings {
    instances: gpu::Buffer,
    count: u32,
}

impl Buildings {
    pub fn new(device: &gpu::Device) -> Self {
        let mut blocks = Vec::with_capacity(1024);
        district(&mut blocks);
        let instances = device.create_buffer_init(&gpu::util::BufferInitDescriptor {
            label: Some("City blocks"),
            contents: bytemuck::cast_slice(&blocks),
            usage: gpu::BufferUsages::VERTEX,
        });
        Self {
            instances,
            count: blocks.len() as u32,
        }
    }

    pub fn draw(&self, pass: &mut gpu::RenderPass<'_>) {
        pass.set_vertex_buffer(0, self.instances.slice(..));
        // Six faces, two triangles per face, upright and mirrored about the road.
        pass.draw(0..72, 0..self.count);
    }
}
