use std::ffi::CString;
use std::num::NonZeroU32;

use glow::{HasContext, NativeProgram, NativeTexture, NativeUniformLocation, NativeVertexArray};
use glutin::config::ConfigTemplateBuilder;
use glutin::context::{
    ContextApi, ContextAttributesBuilder, GlProfile, PossiblyCurrentContext, Version,
};
use glutin::display::{Display, DisplayApiPreference};
use glutin::prelude::*;
use glutin::surface::{Surface, SurfaceAttributesBuilder, SwapInterval, WindowSurface};
use winit::raw_window_handle::{RawDisplayHandle, RawWindowHandle};

use super::batch::{Atlas, Batch, Primitive, Rect};

include!(concat!(env!("OUT_DIR"), "/gl_bindings.rs"));

pub struct Canvas {
    gl: glow::Context,
    context: PossiblyCurrentContext,
    surface: Surface<WindowSurface>,
    program: Option<NativeProgram>,
    vao: Option<NativeVertexArray>,
    shapes: Option<StreamTexture>,
    glyphs: Option<StreamTexture>,
    primitives: Vec<Primitive>,
    atlas: Option<(u64, usize)>,
    constants: Vec<(NativeUniformLocation, u32)>,
    size: [u32; 2],
    texture_limit: u32,
    srgb: bool,
    pub pending: bool,
    pub adapter: String,
}

impl Canvas {
    /// The display and window handles must remain valid until the canvas is dropped.
    pub unsafe fn open(
        display: RawDisplayHandle,
        window: RawWindowHandle,
        size: [u32; 2],
    ) -> Result<Self, String> {
        #[cfg(windows)]
        let api = DisplayApiPreference::Wgl(Some(window));
        #[cfg(target_os = "macos")]
        let api = DisplayApiPreference::Cgl;
        #[cfg(all(unix, not(target_os = "macos")))]
        let api = DisplayApiPreference::EglThenGlx(Box::new(
            winit::platform::x11::register_xlib_error_hook,
        ));

        let display = unsafe { Display::new(display, api) }.map_err(|error| error.to_string())?;
        let template = ConfigTemplateBuilder::new()
            .compatible_with_native_window(window)
            .build();
        let config = unsafe { display.find_configs(template) }
            .map_err(|error| error.to_string())?
            .filter(GlConfig::hardware_accelerated)
            .max_by_key(|config| (config.srgb_capable(), config.num_samples() == 0))
            .ok_or("No hardware OpenGL window format is available")?;
        let attributes = ContextAttributesBuilder::new()
            .with_profile(GlProfile::Core)
            .with_context_api(ContextApi::OpenGl(Some(Version::new(3, 3))))
            .build(Some(window));
        let context = unsafe { display.create_context(&config, &attributes) }
            .map_err(|error| error.to_string())?;
        let [width, height] =
            size.map(|dimension| NonZeroU32::new(dimension).unwrap_or(NonZeroU32::MIN));
        let attributes =
            SurfaceAttributesBuilder::<WindowSurface>::new().build(window, width, height);
        let surface = unsafe { display.create_window_surface(&config, &attributes) }
            .map_err(|error| error.to_string())?;
        let context = context
            .make_current(&surface)
            .map_err(|error| error.to_string())?;
        if let Err(error) = surface.set_swap_interval(&context, SwapInterval::Wait(NonZeroU32::MIN))
        {
            log::debug!("OpenGL swap interval: {error}");
        }
        let gl = unsafe {
            glow::Context::from_loader_function(|name| {
                CString::new(name).map_or(std::ptr::null(), |name| display.get_proc_address(&name))
            })
        };
        let adapter = unsafe { gl.get_parameter_string(glow::RENDERER) };
        let device_name = adapter.to_ascii_lowercase();
        if [
            "llvmpipe",
            "softpipe",
            "swrast",
            "software rasterizer",
            "gdi generic",
            "swiftshader",
        ]
        .into_iter()
        .any(|software| device_name.contains(software))
        {
            return Err(format!("OpenGL selected a software renderer ({adapter})"));
        }
        let texture_limit = unsafe { gl.get_parameter_i32(glow::MAX_TEXTURE_SIZE) }.max(0) as u32;
        if texture_limit < TEXTURE_WIDTH {
            return Err("The OpenGL texture limit is too small for the canvas".into());
        }
        let srgb = unsafe {
            gl.get_framebuffer_attachment_parameter_i32(
                glow::FRAMEBUFFER,
                glow::BACK_LEFT,
                glow::FRAMEBUFFER_ATTACHMENT_COLOR_ENCODING,
            ) as u32
                == glow::SRGB
        };
        let mut canvas = Self {
            gl,
            context,
            surface,
            program: None,
            vao: None,
            shapes: None,
            glyphs: None,
            primitives: Vec::new(),
            atlas: None,
            constants: Vec::new(),
            size: [width.get(), height.get()],
            texture_limit,
            srgb,
            pending: true,
            adapter,
        };
        canvas.initialize()?;
        Ok(canvas)
    }

    fn initialize(&mut self) -> Result<(), String> {
        let gl = &self.gl;
        let program = link_program(gl)?;
        self.program = Some(program);
        self.vao = Some(unsafe { gl.create_vertex_array() }?);
        self.shapes = Some(StreamTexture::new(
            gl,
            0,
            glow::RGBA32UI,
            glow::RGBA_INTEGER,
            16,
        )?);
        self.glyphs = Some(StreamTexture::new(
            gl,
            1,
            glow::R32UI,
            glow::RED_INTEGER,
            4,
        )?);
        unsafe {
            gl.use_program(Some(program));
            gl.bind_vertex_array(self.vao);
            for &(name, unit) in SAMPLERS {
                let location = gl.get_uniform_location(program, name);
                gl.uniform_1_i32(location.as_ref(), unit as i32);
            }
            self.constants
                .extend(CONSTANTS.iter().filter_map(|&(name, offset)| {
                    gl.get_uniform_location(program, name)
                        .map(|location| (location, offset))
                }));
            gl.enable(glow::BLEND);
            gl.blend_func_separate(
                glow::SRC_ALPHA,
                glow::ONE_MINUS_SRC_ALPHA,
                glow::ONE,
                glow::ONE_MINUS_SRC_ALPHA,
            );
            if self.srgb {
                gl.enable(glow::FRAMEBUFFER_SRGB);
            }
        }
        self.check_error()
    }

    pub fn prepare(&mut self, size: [u32; 2]) -> Option<[u32; 2]> {
        let [width, height] = size.map(NonZeroU32::new);
        let (width, height) = width.zip(height)?;
        if self.size != size {
            self.surface.resize(&self.context, width, height);
            self.size = size;
            self.pending = true;
        }
        Some(size)
    }

    pub fn paint(
        &mut self,
        atlas_data: &mut Atlas,
        clear: [f32; 4],
        draw: impl FnOnce(&mut Batch<'_>, Rect),
    ) -> Result<bool, String> {
        if !self.pending {
            return Ok(false);
        }
        let gl = &self.gl;
        let [width, height] = self.size;
        let frame = Rect::new(0.0, 0.0, width as f32, height as f32);
        draw(
            &mut Batch::new(atlas_data, &mut self.primitives, frame),
            frame,
        );
        let shapes = self.shapes.as_mut().expect("OpenGL shape texture");
        let glyphs = self.glyphs.as_mut().expect("OpenGL glyph texture");
        shapes.upload(
            gl,
            self.texture_limit,
            bytemuck::cast_slice(&self.primitives),
            0,
        )?;
        let pixels: &[u8] = bytemuck::cast_slice(&atlas_data.words);
        let atlas = (atlas_data.generation, pixels.len());
        if self.atlas != Some(atlas) {
            let start = self.atlas.map_or(0, |(generation, bytes)| {
                if generation == atlas.0 && bytes <= atlas.1 {
                    bytes
                } else {
                    0
                }
            });
            glyphs.upload(gl, self.texture_limit, pixels, start)?;
        }
        let clear = super::batch::attachment_color(clear, self.srgb);
        unsafe {
            gl.viewport(0, 0, width as i32, height as i32);
            gl.clear_color(clear[0], clear[1], clear[2], clear[3]);
            gl.clear(glow::COLOR_BUFFER_BIT);
            for (location, offset) in &self.constants {
                match offset {
                    0 => gl.uniform_2_f32(Some(location), width as f32, height as f32),
                    8 => gl.uniform_1_u32(Some(location), u32::from(self.srgb)),
                    _ => unreachable!("canvas immediate layout changed"),
                }
            }
            gl.draw_arrays_instanced(glow::TRIANGLES, 0, 6, self.primitives.len() as i32);
        }
        self.check_error()?;
        self.atlas = Some(atlas);
        self.surface
            .swap_buffers(&self.context)
            .map_err(|error| error.to_string())?;
        self.pending = false;
        Ok(false)
    }

    fn check_error(&self) -> Result<(), String> {
        let error = unsafe { self.gl.get_error() };
        if error == glow::NO_ERROR {
            Ok(())
        } else {
            Err(format!("OpenGL error 0x{error:04x}"))
        }
    }
}

impl Drop for Canvas {
    fn drop(&mut self) {
        // The desktop host drops this before destroying its window.
        unsafe {
            for texture in [&self.shapes, &self.glyphs].into_iter().flatten() {
                self.gl.delete_texture(texture.id);
            }
            if let Some(vao) = self.vao {
                self.gl.delete_vertex_array(vao);
            }
            if let Some(program) = self.program {
                self.gl.delete_program(program);
            }
        }
    }
}

struct StreamTexture {
    id: NativeTexture,
    unit: u32,
    internal: u32,
    format: u32,
    stride: usize,
    height: u32,
}

impl StreamTexture {
    fn new(
        gl: &glow::Context,
        unit: u32,
        internal: u32,
        format: u32,
        stride: usize,
    ) -> Result<Self, String> {
        let id = unsafe { gl.create_texture() }?;
        unsafe {
            gl.active_texture(glow::TEXTURE0 + unit);
            gl.bind_texture(glow::TEXTURE_2D, Some(id));
            gl.tex_parameter_i32(
                glow::TEXTURE_2D,
                glow::TEXTURE_MIN_FILTER,
                glow::NEAREST as i32,
            );
            gl.tex_parameter_i32(
                glow::TEXTURE_2D,
                glow::TEXTURE_MAG_FILTER,
                glow::NEAREST as i32,
            );
        }
        Ok(Self {
            id,
            unit,
            internal,
            format,
            stride,
            height: 0,
        })
    }

    fn upload(
        &mut self,
        gl: &glow::Context,
        limit: u32,
        bytes: &[u8],
        mut start: usize,
    ) -> Result<(), String> {
        use glow::PixelUnpackData::Slice;

        let row_bytes = self.stride * TEXTURE_WIDTH as usize;
        let height = bytes.len().div_ceil(row_bytes).max(1) as u32;
        if height > limit {
            return Err("The canvas exceeds the OpenGL texture limit".into());
        }
        unsafe {
            gl.active_texture(glow::TEXTURE0 + self.unit);
            gl.bind_texture(glow::TEXTURE_2D, Some(self.id));
            if height > self.height {
                self.height = height.next_power_of_two().min(limit);
                start = 0;
                gl.tex_image_2d(
                    glow::TEXTURE_2D,
                    0,
                    self.internal as i32,
                    TEXTURE_WIDTH as i32,
                    self.height as i32,
                    0,
                    self.format,
                    glow::UNSIGNED_INT,
                    Slice(None),
                );
            }
            let upload = |offset: usize, data: &[u8]| {
                if data.is_empty() {
                    return;
                }
                let x = offset % row_bytes / self.stride;
                let y = offset / row_bytes;
                let width = (data.len() / self.stride).min(TEXTURE_WIDTH as usize);
                let height = (data.len() / row_bytes).max(1);
                gl.tex_sub_image_2d(
                    glow::TEXTURE_2D,
                    0,
                    x as i32,
                    y as i32,
                    width as i32,
                    height as i32,
                    self.format,
                    glow::UNSIGNED_INT,
                    Slice(Some(data)),
                );
            };
            let row_start = (start.div_ceil(row_bytes) * row_bytes).min(bytes.len());
            let row_end = (bytes.len() / row_bytes * row_bytes).max(row_start);
            upload(start, &bytes[start..row_start]);
            upload(row_start, &bytes[row_start..row_end]);
            upload(row_end, &bytes[row_end..]);
        }
        Ok(())
    }
}

fn link_program(gl: &glow::Context) -> Result<NativeProgram, String> {
    let program = unsafe { gl.create_program() }?;
    let result = (|| {
        for (stage, source) in [
            (
                glow::VERTEX_SHADER,
                include_str!(concat!(env!("OUT_DIR"), "/vertex.glsl")),
            ),
            (
                glow::FRAGMENT_SHADER,
                include_str!(concat!(env!("OUT_DIR"), "/fragment.glsl")),
            ),
        ] {
            let shader = unsafe { gl.create_shader(stage) }?;
            unsafe {
                gl.shader_source(shader, source);
                gl.compile_shader(shader);
                if !gl.get_shader_compile_status(shader) {
                    let error = gl.get_shader_info_log(shader);
                    gl.delete_shader(shader);
                    return Err(format!("Compile OpenGL canvas shader: {error}"));
                }
                gl.attach_shader(program, shader);
                gl.delete_shader(shader);
            }
        }
        unsafe { gl.link_program(program) };
        if unsafe { gl.get_program_link_status(program) } {
            Ok(program)
        } else {
            Err(format!("Link OpenGL canvas: {}", unsafe {
                gl.get_program_info_log(program)
            }))
        }
    })();
    if result.is_err() {
        unsafe { gl.delete_program(program) };
    }
    result
}
