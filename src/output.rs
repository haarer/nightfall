use wasm_bindgen::JsValue;
use wgpu as gpu;

pub enum Output {
    Direct {
        surface: gpu::Surface<'static>,
        config: gpu::SurfaceConfiguration,
    },
    // No browser swapchain here. Both resources belong to the rendering GPU,
    // so Vulkan never has to import an image allocated by the display GPU.
    Copy {
        texture: gpu::Texture,
        buffer: gpu::Buffer,
        pitch: u32,
    },
}

impl Output {
    pub fn new(
        surface: Option<gpu::Surface<'static>>,
        adapter: &gpu::Adapter,
        device: &gpu::Device,
        width: u32,
        height: u32,
    ) -> Result<Self, JsValue> {
        if let Some(surface) = surface {
            let mut config = surface
                .get_default_config(adapter, width, height)
                .ok_or("No compatible canvas format")?;
            // The final shader performs display encoding and dithering.
            config.format = config.format.remove_srgb_suffix();
            surface.configure(device, &config);
            Ok(Self::Direct { surface, config })
        } else {
            Ok(Self::private(device, width, height))
        }
    }

    fn private(device: &gpu::Device, width: u32, height: u32) -> Self {
        let pitch = (width * 4).next_multiple_of(gpu::COPY_BYTES_PER_ROW_ALIGNMENT);
        let texture = device.create_texture(&gpu::TextureDescriptor {
            label: Some("Private display texture"),
            size: gpu::Extent3d {
                width,
                height,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: gpu::TextureDimension::D2,
            format: gpu::TextureFormat::Rgba8Unorm,
            usage: gpu::TextureUsages::RENDER_ATTACHMENT | gpu::TextureUsages::COPY_SRC,
            view_formats: &[],
        });
        let buffer = device.create_buffer(&gpu::BufferDescriptor {
            label: Some("Display readback"),
            size: u64::from(pitch) * u64::from(height),
            usage: gpu::BufferUsages::COPY_DST | gpu::BufferUsages::MAP_READ,
            mapped_at_creation: false,
        });
        Self::Copy {
            texture,
            buffer,
            pitch,
        }
    }

    pub fn format(&self) -> gpu::TextureFormat {
        match self {
            Self::Direct { config, .. } => config.format,
            Self::Copy { texture, .. } => texture.format(),
        }
    }

    pub fn size(&self) -> (u32, u32) {
        match self {
            Self::Direct { config, .. } => (config.width, config.height),
            Self::Copy { texture, .. } => (texture.width(), texture.height()),
        }
    }

    pub fn resize(&mut self, device: &gpu::Device, width: u32, height: u32) {
        match self {
            Self::Direct { surface, config } => {
                config.width = width;
                config.height = height;
                surface.configure(device, config);
            }
            Self::Copy { .. } => *self = Self::private(device, width, height),
        }
    }

    pub fn submit(
        &self,
        device: &gpu::Device,
        queue: &gpu::Queue,
        mut encoder: gpu::CommandEncoder,
        draw: impl FnOnce(&mut gpu::CommandEncoder, &gpu::TextureView),
    ) -> Result<JsValue, JsValue> {
        match self {
            Self::Direct { surface, config } => {
                use gpu::CurrentSurfaceTexture as Frame;
                let frame = match surface.get_current_texture() {
                    Frame::Success(frame) | Frame::Suboptimal(frame) => frame,
                    Frame::Outdated => {
                        surface.configure(device, config);
                        queue.submit([encoder.finish()]);
                        return Ok(JsValue::UNDEFINED);
                    }
                    Frame::Timeout | Frame::Occluded => {
                        // The encoder may also contain the first skyline pass.
                        queue.submit([encoder.finish()]);
                        return Ok(JsValue::UNDEFINED);
                    }
                    Frame::Lost => return Err("Canvas surface lost".into()),
                    Frame::Validation => return Err("Canvas texture validation failed".into()),
                };
                draw(
                    &mut encoder,
                    &frame.texture.create_view(&Default::default()),
                );
                queue.submit([encoder.finish()]);
                queue.present(frame);
                Ok(JsValue::UNDEFINED)
            }
            Self::Copy {
                texture,
                buffer,
                pitch,
            } => {
                draw(&mut encoder, &texture.create_view(&Default::default()));
                encoder.copy_texture_to_buffer(
                    texture.as_image_copy(),
                    gpu::TexelCopyBufferInfo {
                        buffer,
                        layout: gpu::TexelCopyBufferLayout {
                            bytes_per_row: Some(*pitch),
                            ..Default::default()
                        },
                    },
                    texture.size(),
                );
                queue.submit([encoder.finish()]);
                // JS maps the native buffer directly, without copying pixels
                // through the WASM heap. It unmaps before the next submission.
                Ok(buffer
                    .as_webgpu()
                    .ok_or("Readback requires WebGPU")?
                    .clone()
                    .into())
            }
        }
    }
}
