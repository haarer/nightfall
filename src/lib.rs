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
    cache: Option<CityCache>,
}

// The same radiance field supplies the visible skyline and its mirror image.
// Only a change of viewpoint or resolution requires a new architectural pass.
struct CityCache {
    view: gpu::TextureView,
    weather_inputs: gpu::BindGroup,
}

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
            size: std::mem::size_of::<[f32; 12]>() as u64,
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
        // detail by encoding the cached sky in an sRGB render target.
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
        let city = pipeline(&device, "Skyline", CITY, city_format);
        let weather = pipeline(&device, "Wet deck and air", WEATHER, output.format());
        let city_inputs = device.create_bind_group(&gpu::BindGroupDescriptor {
            label: Some("Skyline inputs"),
            layout: &city.get_bind_group_layout(0),
            entries: &[
                entry(0, uniforms.as_entire_binding()),
                entry(1, gpu::BindingResource::Sampler(&sampler)),
                entry(2, gpu::BindingResource::TextureView(&noise)),
            ],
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
            cache: None,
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
            self.cache = None;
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
        let mut encoder = self.device.create_command_encoder(&Default::default());
        if self.cache.is_none() {
            let cache = self.create_cache();
            draw(&mut encoder, &self.city, &self.city_inputs, &cache.view);
            self.cache = Some(cache);
        }
        let inputs = &self.cache.as_ref().unwrap().weather_inputs;
        self.output
            .submit(&self.device, &self.queue, encoder, |encoder, view| {
                draw(encoder, &self.weather, inputs, view);
            })
    }
}

impl Renderer {
    fn create_cache(&self) -> CityCache {
        let (width, height) = self.output.size();
        let texture = self.device.create_texture(&gpu::TextureDescriptor {
            label: Some("Skyline radiance"),
            size: gpu::Extent3d {
                width,
                height,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: gpu::TextureDimension::D2,
            format: self.city_format,
            usage: gpu::TextureUsages::RENDER_ATTACHMENT | gpu::TextureUsages::TEXTURE_BINDING,
            view_formats: &[],
        });
        let view = texture.create_view(&Default::default());
        let weather_inputs = self.device.create_bind_group(&gpu::BindGroupDescriptor {
            label: Some("Atmosphere inputs"),
            layout: &self.weather.get_bind_group_layout(0),
            entries: &[
                entry(0, self.uniforms.as_entire_binding()),
                entry(1, gpu::BindingResource::Sampler(&self.sampler)),
                entry(2, gpu::BindingResource::TextureView(&self.noise)),
                entry(3, gpu::BindingResource::TextureView(&view)),
            ],
        });
        CityCache {
            view,
            weather_inputs,
        }
    }
}

fn entry(binding: u32, resource: gpu::BindingResource<'_>) -> gpu::BindGroupEntry<'_> {
    gpu::BindGroupEntry { binding, resource }
}

fn pipeline(
    device: &gpu::Device,
    label: &str,
    source: &'static str,
    format: gpu::TextureFormat,
) -> gpu::RenderPipeline {
    let shader = device.create_shader_module(gpu::ShaderModuleDescriptor {
        label: Some(label),
        source: gpu::ShaderSource::Wgsl(source.into()),
    });
    device.create_render_pipeline(&gpu::RenderPipelineDescriptor {
        label: Some(label),
        layout: None,
        vertex: gpu::VertexState {
            module: &shader,
            entry_point: Some("triangle"),
            compilation_options: Default::default(),
            buffers: &[],
        },
        fragment: Some(gpu::FragmentState {
            module: &shader,
            entry_point: Some("main"),
            compilation_options: Default::default(),
            targets: &[Some(format.into())],
        }),
        primitive: Default::default(),
        depth_stencil: None,
        multisample: Default::default(),
        multiview_mask: None,
        cache: None,
    })
}

fn draw(
    encoder: &mut gpu::CommandEncoder,
    pipeline: &gpu::RenderPipeline,
    inputs: &gpu::BindGroup,
    target: &gpu::TextureView,
) {
    let mut pass = encoder.begin_render_pass(&gpu::RenderPassDescriptor {
        color_attachments: &[Some(gpu::RenderPassColorAttachment {
            view: target,
            depth_slice: None,
            resolve_target: None,
            ops: gpu::Operations {
                load: gpu::LoadOp::Clear(gpu::Color::BLACK),
                store: gpu::StoreOp::Store,
            },
        })],
        ..Default::default()
    });
    pass.set_pipeline(pipeline);
    pass.set_bind_group(0, inputs, &[]);
    pass.draw(0..3, 0..1);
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
