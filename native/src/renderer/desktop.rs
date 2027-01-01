use winit::raw_window_handle::{HasDisplayHandle, HasWindowHandle};
use winit::window::Window;

use crate::appearance::RendererPreference;

use super::batch::{Atlas, Batch, Rect};
#[cfg(feature = "experimental-opengl")]
use super::gl;
use super::{Graphics as Vulkan, surface::Target};

pub enum Graphics {
    Vulkan(Box<Vulkan>),
    #[cfg(feature = "experimental-opengl")]
    OpenGl(Box<gl::Canvas>),
}

impl Graphics {
    /// The returned renderer must be dropped before the window.
    pub unsafe fn open(window: &Window, preference: RendererPreference) -> Result<Self, String> {
        let display = window
            .display_handle()
            .map_err(|error| error.to_string())?
            .as_raw();
        let handle = window
            .window_handle()
            .map_err(|error| error.to_string())?
            .as_raw();
        let extent = window.inner_size();
        let size = [extent.width, extent.height];
        let vulkan = || -> Result<Self, String> {
            let mut graphics = unsafe { Vulkan::open(Target::Desktop(display, handle)) }?;
            graphics
                .prepare(size)
                .map_err(|error| format!("Create Vulkan swapchain: {error}"))?;
            Ok(Self::Vulkan(Box::new(graphics)))
        };
        #[cfg(feature = "experimental-opengl")]
        {
            let opengl = || {
                unsafe { gl::Canvas::open(display, handle, size) }
                    .map(Box::new)
                    .map(Self::OpenGl)
            };
            if preference == RendererPreference::OpenGl {
                opengl().or_else(|error| {
                    log::warn!("OpenGL unavailable: {error}");
                    vulkan().map_err(|vulkan| format!("OpenGL: {error}\nVulkan: {vulkan}"))
                })
            } else {
                vulkan().or_else(|error| {
                    log::warn!("Vulkan unavailable: {error}");
                    opengl().map_err(|opengl| format!("Vulkan: {error}\nOpenGL: {opengl}"))
                })
            }
        }
        #[cfg(not(feature = "experimental-opengl"))]
        {
            let _ = preference;
            vulkan()
        }
    }

    pub fn description(&self) -> String {
        match self {
            Self::Vulkan(renderer) => {
                let api = if cfg!(target_os = "macos") {
                    "Vulkan (MoltenVK)"
                } else {
                    "Vulkan"
                };
                format!("{api} · {}", renderer.device.adapter_name())
            }
            #[cfg(feature = "experimental-opengl")]
            Self::OpenGl(renderer) => format!("OpenGL · {}", renderer.adapter),
        }
    }

    pub fn prepare(&mut self, size: [u32; 2]) -> Result<Option<[u32; 2]>, String> {
        match self {
            Self::Vulkan(graphics) => graphics.prepare(size).map_err(|error| error.to_string()),
            #[cfg(feature = "experimental-opengl")]
            Self::OpenGl(graphics) => Ok(graphics.prepare(size)),
        }
    }

    pub fn invalidate(&mut self, area: Rect) {
        match self {
            Self::Vulkan(graphics) => graphics.invalidate(area),
            #[cfg(feature = "experimental-opengl")]
            Self::OpenGl(graphics) => graphics.pending = true,
        }
    }

    pub fn pending(&self) -> bool {
        match self {
            Self::Vulkan(graphics) => graphics.pending(),
            #[cfg(feature = "experimental-opengl")]
            Self::OpenGl(graphics) => graphics.pending,
        }
    }

    pub fn paint(
        &mut self,
        atlas: &mut Atlas,
        clear: [f32; 4],
        draw: impl FnOnce(&mut Batch<'_>, Rect),
    ) -> Result<bool, String> {
        match self {
            Self::Vulkan(graphics) => graphics
                .paint(atlas, clear, draw)
                .map_err(|error| error.to_string()),
            #[cfg(feature = "experimental-opengl")]
            Self::OpenGl(graphics) => graphics.paint(atlas, clear, draw),
        }
    }
}
