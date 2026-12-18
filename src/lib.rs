mod city;
mod freighter;
mod output;
mod scene;

use scene::Camera;
use wasm_bindgen::prelude::*;
use web_sys::HtmlCanvasElement;
use wgpu as gpu;

const CITY: &str = concat!(include_str!("common.wgsl"), include_str!("city.wgsl"));
const WEATHER: &str = concat!(
    include_str!("common.wgsl"),
    include_str!("journey.wgsl"),
    include_str!("weather.wgsl")
);

#[wasm_bindgen]
pub struct Renderer {
    output: output::Output,
    device: gpu::Device,
    queue: gpu::Queue,
    uniforms: gpu::Buffer,
    camera: Camera,
    city: gpu::RenderPipeline,
    city_format: gpu::TextureFormat,
    city_inputs: gpu::BindGroup,
    weather: gpu::RenderPipeline,
    noise: gpu::TextureView,
    sampler: gpu::Sampler,
    buildings: city::Buildings,
    freighter: freighter::Freighter,
    targets: CityTargets,
}

// Reuse the allocations, never the contents: both views are drawn each frame.
struct CityTargets {
    color: gpu::TextureView,
    depth: gpu::TextureView,
    weather_inputs: gpu::BindGroup,
}

const DEPTH: gpu::TextureFormat = gpu::TextureFormat::Depth24Plus;

#[wasm_bindgen]
impl Renderer {
    pub async fn create(
        canvas: HtmlCanvasElement,
        mode: &str,
        copy: bool,
    ) -> Result<Renderer, JsValue> {
        console_error_panic_hook::set_once();
        let (backends, power_preference) = match mode {
            "low-power" => (
                gpu::Backends::BROWSER_WEBGPU,
                gpu::PowerPreference::LowPower,
            ),
            "high-performance" => (
                gpu::Backends::BROWSER_WEBGPU,
                gpu::PowerPreference::HighPerformance,
            ),
            "webgl2" => (gpu::Backends::GL, gpu::PowerPreference::None),
            _ => return Err("Unknown graphics mode".into()),
        };
        let webgl = backends == gpu::Backends::GL;
        let instance = gpu::Instance::new(gpu::InstanceDescriptor {
            backends,
            ..gpu::InstanceDescriptor::new_without_display_handle()
        });
        let size = (canvas.width().max(1), canvas.height().max(1));
        let surface = if copy {
            None
        } else {
            Some(
                instance
                    .create_surface(gpu::SurfaceTarget::Canvas(canvas))
                    .map_err(|e| e.to_string())?,
            )
        };
        let adapter = instance
            .request_adapter(&gpu::RequestAdapterOptions {
                power_preference,
                compatible_surface: surface.as_ref(),
                ..Default::default()
            })
            .await
            .map_err(|e| e.to_string())?;
        let required_limits = if webgl {
            gpu::Limits::downlevel_webgl2_defaults().using_resolution(adapter.limits())
        } else {
            gpu::Limits::default()
        };
        let (device, queue) = adapter
            .request_device(&gpu::DeviceDescriptor {
                required_limits,
                ..Default::default()
            })
            .await
            .map_err(|e| e.to_string())?;
        let validation = device.push_error_scope(gpu::ErrorFilter::Validation);
        let output = output::Output::new(surface, &adapter, &device, size.0, size.1)?;
        let uniforms = device.create_buffer(&gpu::BufferDescriptor {
            label: Some("Scene clock and camera"),
            size: std::mem::size_of::<scene::Uniforms>() as u64,
            usage: gpu::BufferUsages::UNIFORM | gpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let noise = noise_field(&device, &queue);
        let sampler = device.create_sampler(&gpu::SamplerDescriptor {
            address_mode_u: gpu::AddressMode::Repeat,
            address_mode_v: gpu::AddressMode::Repeat,
            mag_filter: gpu::FilterMode::Linear,
            min_filter: gpu::FilterMode::Linear,
            ..Default::default()
        });
        // WebGL 2 without EXT_color_buffer_float can still preserve shadow
        // detail by encoding the city in an sRGB render target.
        let city_format = if webgl
            && !adapter
                .get_texture_format_features(gpu::TextureFormat::Rgba16Float)
                .allowed_usages
                .contains(gpu::TextureUsages::RENDER_ATTACHMENT)
        {
            gpu::TextureFormat::Rgba8UnormSrgb
        } else {
            gpu::TextureFormat::Rgba16Float
        };
        let city = pipeline(
            &device,
            &shader(&device, "Skyline", CITY),
            Layer::City,
            city_format,
        );
        let weather = pipeline(
            &device,
            &shader(&device, "Wet deck and air", WEATHER),
            Layer::Weather,
            output.format(),
        );
        let buildings = city::Buildings::new(&device);
        let freighter =
            freighter::Freighter::new(&device, city_format, &uniforms, &sampler, &noise);
        let targets = CityTargets::new(
            &device,
            size,
            city_format,
            &weather,
            &uniforms,
            &sampler,
            &noise,
        );
        let city_inputs = device.create_bind_group(&gpu::BindGroupDescriptor {
            label: Some("Skyline inputs"),
            layout: &city.get_bind_group_layout(0),
            entries: &[entry(0, uniforms.as_entire_binding())],
        });
        if let Some(error) = validation.pop().await {
            return Err(error.to_string().into());
        }
        Ok(Self {
            output,
            device,
            queue,
            uniforms,
            camera: Camera::WINDOW,
            city,
            city_format,
            city_inputs,
            weather,
            noise,
            sampler,
            buildings,
            freighter,
            targets,
        })
    }

    pub fn adapter_info(&self) -> JsValue {
        match self.device.as_webgpu() {
            Some(device) => device.adapter_info().into(),
            None => JsValue::UNDEFINED,
        }
    }

    pub fn resize(&mut self, width: u32, height: u32) {
        if (width, height) != self.output.size() && width > 0 && height > 0 {
            self.output.resize(&self.device, width, height);
            self.targets = CityTargets::new(
                &self.device,
                (width, height),
                self.city_format,
                &self.weather,
                &self.uniforms,
                &self.sampler,
                &self.noise,
            );
        }
    }

    pub fn render(
        &mut self,
        seconds: f64,
        music_seconds: f64,
        journey: f64,
    ) -> Result<JsValue, JsValue> {
        let (width, height) = self.output.size();
        let params = self
            .camera
            .uniforms(width, height, seconds, music_seconds, journey);
        self.queue
            .write_buffer(&self.uniforms, 0, bytemuck::cast_slice(&params));
        let encoder = self.device.create_command_encoder(&Default::default());
        let targets = &self.targets;
        self.output
            .submit(&self.device, &self.queue, encoder, |encoder, view| {
                {
                    let mut pass = begin_pass(encoder, &targets.color, Some(&targets.depth));
                    pass.set_pipeline(&self.city);
                    pass.set_bind_group(0, &self.city_inputs, &[]);
                    self.buildings.draw(&mut pass);
                    if (0.0..74.0).contains(&journey) {
                        self.freighter.draw(&mut pass);
                    }
                }
                let mut pass = begin_pass(encoder, view, None);
                pass.set_pipeline(&self.weather);
                pass.set_bind_group(0, &targets.weather_inputs, &[]);
                pass.draw(0..3, 0..1);
            })
    }
}

impl CityTargets {
    fn new(
        device: &gpu::Device,
        (width, height): (u32, u32),
        format: gpu::TextureFormat,
        weather: &gpu::RenderPipeline,
        uniforms: &gpu::Buffer,
        sampler: &gpu::Sampler,
        noise: &gpu::TextureView,
    ) -> Self {
        let descriptor = gpu::TextureDescriptor {
            label: Some("City radiance and distance"),
            size: gpu::Extent3d {
                width,
                height,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: gpu::TextureDimension::D2,
            format,
            usage: gpu::TextureUsages::RENDER_ATTACHMENT | gpu::TextureUsages::TEXTURE_BINDING,
            view_formats: &[],
        };
        let color = device
            .create_texture(&descriptor)
            .create_view(&Default::default());
        let depth = device
            .create_texture(&gpu::TextureDescriptor {
                label: Some("City depth"),
                format: DEPTH,
                usage: gpu::TextureUsages::RENDER_ATTACHMENT,
                ..descriptor
            })
            .create_view(&Default::default());
        let weather_inputs = device.create_bind_group(&gpu::BindGroupDescriptor {
            label: Some("Atmosphere inputs"),
            layout: &weather.get_bind_group_layout(0),
            entries: &[
                entry(0, uniforms.as_entire_binding()),
                entry(1, gpu::BindingResource::Sampler(sampler)),
                entry(2, gpu::BindingResource::TextureView(noise)),
                entry(3, gpu::BindingResource::TextureView(&color)),
            ],
        });
        Self {
            color,
            depth,
            weather_inputs,
        }
    }
}

fn entry(binding: u32, resource: gpu::BindingResource<'_>) -> gpu::BindGroupEntry<'_> {
    gpu::BindGroupEntry { binding, resource }
}

fn shader(device: &gpu::Device, label: &str, source: &'static str) -> gpu::ShaderModule {
    device.create_shader_module(gpu::ShaderModuleDescriptor {
        label: Some(label),
        source: gpu::ShaderSource::Wgsl(source.into()),
    })
}

#[derive(Clone, Copy, PartialEq)]
enum Layer {
    City,
    Hull,
    Lights,
    Weather,
}

fn pipeline(
    device: &gpu::Device,
    shader: &gpu::ShaderModule,
    layer: Layer,
    format: gpu::TextureFormat,
) -> gpu::RenderPipeline {
    let (label, vertex, fragment, buffers): (_, _, _, &[Option<gpu::VertexBufferLayout<'_>>]) =
        match layer {
            Layer::City => ("Skyline", "building", "main", &[Some(city::LAYOUT)]),
            Layer::Hull => ("Freighter", "flight", "hull", &[Some(freighter::LAYOUT)]),
            Layer::Lights => ("Ion drives", "flight", "lights", &[Some(freighter::LAYOUT)]),
            Layer::Weather => ("Wet deck and air", "triangle", "main", &[]),
        };
    let mut target: gpu::ColorTargetState = format.into();
    if layer == Layer::Lights {
        // Preserve the atmospheric distance in alpha behind the glow.
        target.write_mask = gpu::ColorWrites::COLOR;
        target.blend = Some(gpu::BlendState {
            color: gpu::BlendComponent {
                src_factor: gpu::BlendFactor::One,
                dst_factor: gpu::BlendFactor::One,
                operation: gpu::BlendOperation::Add,
            },
            alpha: gpu::BlendComponent::REPLACE,
        });
    }
    device.create_render_pipeline(&gpu::RenderPipelineDescriptor {
        label: Some(label),
        layout: None,
        vertex: gpu::VertexState {
            module: shader,
            entry_point: Some(vertex),
            compilation_options: Default::default(),
            buffers,
        },
        fragment: Some(gpu::FragmentState {
            module: shader,
            entry_point: Some(fragment),
            compilation_options: Default::default(),
            targets: &[Some(target)],
        }),
        primitive: gpu::PrimitiveState {
            cull_mode: (layer == Layer::City).then_some(gpu::Face::Back),
            ..Default::default()
        },
        depth_stencil: (layer != Layer::Weather).then_some(gpu::DepthStencilState {
            format: DEPTH,
            depth_write_enabled: Some(layer != Layer::Lights),
            depth_compare: Some(gpu::CompareFunction::Less),
            stencil: Default::default(),
            bias: Default::default(),
        }),
        multisample: Default::default(),
        multiview_mask: None,
        cache: None,
    })
}

fn begin_pass<'a>(
    encoder: &'a mut gpu::CommandEncoder,
    target: &gpu::TextureView,
    depth: Option<&gpu::TextureView>,
) -> gpu::RenderPass<'a> {
    encoder.begin_render_pass(&gpu::RenderPassDescriptor {
        color_attachments: &[Some(gpu::RenderPassColorAttachment {
            view: target,
            depth_slice: None,
            resolve_target: None,
            ops: gpu::Operations {
                load: gpu::LoadOp::Clear(gpu::Color::BLACK),
                store: gpu::StoreOp::Store,
            },
        })],
        depth_stencil_attachment: depth.map(|view| gpu::RenderPassDepthStencilAttachment {
            view,
            depth_ops: Some(gpu::Operations {
                load: gpu::LoadOp::Clear(1.0),
                store: gpu::StoreOp::Discard,
            }),
            stencil_ops: None,
        }),
        ..Default::default()
    })
}

fn noise_field(device: &gpu::Device, queue: &gpu::Queue) -> gpu::TextureView {
    use gpu::util::DeviceExt;
    let mut seed = 0x94b6_13c7_u32;
    let mut bytes = vec![0; 256 * 256 * 4];
    for value in &mut bytes {
        seed ^= seed << 13;
        seed ^= seed >> 17;
        seed ^= seed << 5;
        *value = seed as u8;
    }
    let texture = device.create_texture_with_data(
        queue,
        &gpu::TextureDescriptor {
            label: Some("Tileable noise"),
            size: gpu::Extent3d {
                width: 256,
                height: 256,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: gpu::TextureDimension::D2,
            format: gpu::TextureFormat::Rgba8Unorm,
            usage: gpu::TextureUsages::TEXTURE_BINDING,
            view_formats: &[],
        },
        gpu::util::TextureDataOrder::LayerMajor,
        &bytes,
    );
    texture.create_view(&Default::default())
}
