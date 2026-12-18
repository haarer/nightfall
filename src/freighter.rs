use crate::{entry, pipeline, Layer};
use wgpu::{self as gpu, util::DeviceExt};

// Ship-local metres: -X bow, +Y up, -Z port. The same indexed mesh is
// instanced upright and reflected. Only its rigid transform changes in flight.
type Vertex = [[f32; 4]; 3];
pub const LAYOUT: gpu::VertexBufferLayout<'static> = gpu::VertexBufferLayout {
    array_stride: std::mem::size_of::<Vertex>() as u64,
    step_mode: gpu::VertexStepMode::Vertex,
    attributes: &gpu::vertex_attr_array![0 => Float32x4, 1 => Float32x4, 2 => Float32x4],
};

const ALLOY: f32 = 0.0;
const CARGO: f32 = 1.0;
const BRIDGE: f32 = 2.0;
const DRIVE: f32 = 3.0;
const NOZZLE: f32 = 4.0;
const PLUME: f32 = 5.0;
const BEACON: f32 = 6.0;

#[derive(Default)]
struct Mesh {
    vertices: Vec<Vertex>,
    indices: Vec<u16>,
}

impl Mesh {
    // Each face owns its normal and UVs, including the bevels and end caps.
    fn quad(
        &mut self,
        corners: [[f32; 3]; 4],
        normal: [f32; 3],
        extent: [f32; 2],
        kind: f32,
        seed: f32,
    ) {
        let first = self.vertices.len() as u16;
        let [nx, ny, nz] = normal;
        for ([x, y, z], [u, v]) in corners
            .into_iter()
            .zip([[0., 0.], [1., 0.], [1., 1.], [0., 1.]])
        {
            self.vertices.push([
                [x, y, z, kind],
                [u, v, extent[0], extent[1]],
                [nx, ny, nz, seed],
            ]);
        }
        self.indices.extend([0, 1, 2, 0, 2, 3].map(|i| first + i));
    }

    // Join two chamfered cross-sections. Different radii give the prow its
    // rake and the engines their flared bells, with real sloped surfaces.
    fn shell(
        &mut self,
        ends: [f32; 2],
        center: [f32; 2],
        radii: [[f32; 2]; 2],
        kind: f32,
        seed: f32,
    ) {
        let [x0, x1] = ends;
        let [y, z] = center;
        let bevel = if kind == CARGO {
            0.93
        } else if kind == DRIVE || kind == NOZZLE {
            0.4142
        } else {
            0.68
        };
        let ring = [
            [-bevel, -1.],
            [bevel, -1.],
            [1., -bevel],
            [1., bevel],
            [bevel, 1.],
            [-bevel, 1.],
            [-1., bevel],
            [-1., -bevel],
        ];
        let section = |x, [h, d]: [f32; 2]| ring.map(|[a, b]| [x, y + a * h, z + b * d]);
        let a = section(x0, radii[0]);
        let b = section(x1, radii[1]);
        for i in 0..8 {
            let j = (i + 1) % 8;
            let dy = a[j][1] - a[i][1];
            let dz = a[j][2] - a[i][2];
            let length = dy.hypot(dz);
            let ny = dz / length;
            let nz = -dy / length;
            let nx = -((b[i][1] - a[i][1]) * ny + (b[i][2] - a[i][2]) * nz) / (x1 - x0);
            self.quad(
                [a[i], b[i], b[j], a[j]],
                [nx, ny, nz],
                [x1 - x0, length],
                kind,
                seed,
            );
        }
        for (points, [h, d], sign) in [(a, radii[0], -1.), (b, radii[1], 1.)] {
            let first = self.vertices.len() as u16;
            for ([x, y, z], [v, u]) in points.into_iter().zip(ring) {
                self.vertices.push([
                    [x, y, z, kind],
                    [u * 0.5 + 0.5, v * 0.5 + 0.5, 2. * d, 2. * h],
                    [sign, 0., 0., seed],
                ]);
            }
            for i in 1..7 {
                self.indices.extend([first, first + i, first + i + 1]);
            }
        }
    }

    fn module(&mut self, [x, y, z]: [f32; 3], [w, h, d]: [f32; 3], kind: f32, seed: f32) {
        self.shell(
            [x - w * 0.5, x + w * 0.5],
            [y, z],
            [[h * 0.5, d * 0.5]; 2],
            kind,
            seed,
        );
    }

    fn vessel(&mut self) {
        // Tapered bow, load-bearing spine and stern machinery.
        self.shell([-222., -183.], [-3., 0.], [[6., 9.], [28., 30.]], ALLOY, 1.);
        self.shell(
            [-183., -128.],
            [-3., 0.],
            [[28., 30.], [21., 24.]],
            ALLOY,
            2.,
        );
        self.module([0., 0., 0.], [268., 32., 42.], ALLOY, 3.);
        self.module([155., 3., 0.], [62., 76., 70.], ALLOY, 4.);
        self.shell([186., 199.], [3., 0.], [[38., 35.], [26., 27.]], ALLOY, 5.);
        for side in [-1., 1.] {
            self.module([-159., -1., side * 27.], [58., 8., 5.], BRIDGE, 1.);
            self.module([151., 6., side * 35.], [42., 35., 6.], ALLOY, 6.);
            self.module([0., -27., side * 28.], [268., 4., 5.], ALLOY, 7.);
            // Two independent rows of containers, with gaps between the cradles.
            for bay in 0..10 {
                let x = -112.5 + 25. * bay as f32;
                let seed = (bay as f32 + 1.) * side;
                let height = 50. + ((bay * 7 + 4) % 15) as f32;
                self.module(
                    [x, height * 0.5 - 26., side * 17.],
                    [23.4, height, 32.],
                    CARGO,
                    seed,
                );
                self.module([x, -29., side * 17.], [19., 4., 33.], ALLOY, seed);
            }
            for y in [-16., 21.] {
                let axis = [y, side * 23.];
                self.shell([173., 204.], axis, [[14., 14.], [12., 12.]], DRIVE, side);
                self.shell([204., 216.], axis, [[10., 10.], [13., 13.]], DRIVE, side);
                self.shell([215.5, 218.], axis, [[12., 12.]; 2], NOZZLE, side);
            }
        }
        // Bridge tower, observation deck and dorsal communications mast.
        self.module([149., 49., 0.], [23., 22., 24.], ALLOY, 8.);
        self.module([143., 61., 0.], [49., 9., 44.], BRIDGE, 2.);
        self.module([152., 72., 0.], [1.4, 16., 1.4], ALLOY, 9.);
        self.module([162., 69., 3.], [0.8, 11., 0.8], ALLOY, 10.);
    }

    // Emissive quads attach to the same local axes as the solid parts. They
    // depth-test against both hull and buildings, without writing depth.
    fn lights(&mut self) {
        for z in [-23., 23.] {
            for y in [-16., 21.] {
                self.quad(
                    [
                        [218., y - 14., z],
                        [348., y - 21., z],
                        [348., y + 21., z],
                        [218., y + 14., z],
                    ],
                    [0., 0., -1.],
                    [130., 42.],
                    PLUME,
                    z + y,
                );
            }
        }
        for [x, y, z] in [[152., 80., -1.], [-222., -3., -9.], [183., 36., -29.]] {
            self.quad(
                [
                    [x - 8., y - 8., z],
                    [x + 8., y - 8., z],
                    [x + 8., y + 8., z],
                    [x - 8., y + 8., z],
                ],
                [0., 0., -1.],
                [16., 16.],
                BEACON,
                x,
            );
        }
    }
}

struct Part {
    pipeline: gpu::RenderPipeline,
    inputs: gpu::BindGroup,
    indices: std::ops::Range<u32>,
}

pub struct Freighter {
    vertices: gpu::Buffer,
    indices: gpu::Buffer,
    parts: [Part; 2],
}

impl Freighter {
    pub fn new(
        device: &gpu::Device,
        format: gpu::TextureFormat,
        uniforms: &gpu::Buffer,
        sampler: &gpu::Sampler,
        noise: &gpu::TextureView,
    ) -> Self {
        let mut mesh = Mesh::default();
        mesh.vessel();
        let opaque = mesh.indices.len() as u32;
        mesh.lights();
        let shader = crate::shader(
            device,
            "Freighter",
            concat!(include_str!("common.wgsl"), include_str!("freighter.wgsl")),
        );
        let part = |layer, indices| {
            let pipeline = pipeline(device, &shader, layer, format);
            let inputs = device.create_bind_group(&gpu::BindGroupDescriptor {
                label: Some("Freighter inputs"),
                layout: &pipeline.get_bind_group_layout(0),
                entries: &[
                    entry(0, uniforms.as_entire_binding()),
                    entry(1, gpu::BindingResource::Sampler(sampler)),
                    entry(2, gpu::BindingResource::TextureView(noise)),
                ],
            });
            Part {
                pipeline,
                inputs,
                indices,
            }
        };
        Self {
            vertices: device.create_buffer_init(&gpu::util::BufferInitDescriptor {
                label: Some("Vessel vertices"),
                contents: bytemuck::cast_slice(&mesh.vertices),
                usage: gpu::BufferUsages::VERTEX,
            }),
            indices: device.create_buffer_init(&gpu::util::BufferInitDescriptor {
                label: Some("Vessel triangles"),
                contents: bytemuck::cast_slice(&mesh.indices),
                usage: gpu::BufferUsages::INDEX,
            }),
            parts: [
                part(Layer::Hull, 0..opaque),
                part(Layer::Lights, opaque..mesh.indices.len() as u32),
            ],
        }
    }

    pub fn draw(&self, pass: &mut gpu::RenderPass<'_>) {
        pass.set_vertex_buffer(0, self.vertices.slice(..));
        pass.set_index_buffer(self.indices.slice(..), gpu::IndexFormat::Uint16);
        for part in &self.parts {
            pass.set_pipeline(&part.pipeline);
            pass.set_bind_group(0, &part.inputs, &[]);
            pass.draw_indexed(part.indices.clone(), 0, 0..2);
        }
    }
}
