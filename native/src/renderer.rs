pub mod batch;
pub mod chart;
#[cfg(feature = "desktop")]
pub mod desktop;
mod device;
#[cfg(feature = "experimental-opengl")]
mod gl;
pub mod globe;
pub mod motion;
pub mod surface;
mod swapchain;
pub mod text;

use ash::vk;
use std::sync::Arc;

use batch::{Atlas, Batch, Rect};
use device::{AtlasUpload, Device, Flight};
use surface::Target;
use swapchain::{Layout, Swapchain, frame_rect};

pub struct Graphics {
    swapchain: Option<Swapchain>,
    flights: [Flight; 2],
    pixels: AtlasUpload,
    layout: Layout,
    device: Arc<Device>,
    next: usize,
    requested: [u32; 2],
    pending: bool,
}

impl Graphics {
    /// The target's window must outlive this renderer, including swapchain teardown.
    pub unsafe fn open(target: Target) -> Result<Self, String> {
        let device = unsafe { Device::open(target) }?;
        let layout = Layout::new(device.clone())
            .map_err(|error| format!("Create Vulkan bindings: {error}"))?;
        let pixels = AtlasUpload::new(device.clone())
            .map_err(|error| format!("Allocate Vulkan atlas: {error}"))?;
        let flight = || {
            Flight::new(device.clone(), layout.descriptors, &pixels)
                .map_err(|error| format!("Allocate Vulkan frame: {error}"))
        };
        let flights = [flight()?, flight()?];
        Ok(Self {
            swapchain: None,
            flights,
            pixels,
            layout,
            device,
            next: 0,
            requested: [0; 2],
            pending: false,
        })
    }

    pub fn prepare(&mut self, requested: [u32; 2]) -> Result<Option<[u32; 2]>, vk::Result> {
        if requested.contains(&0) {
            return Ok(None);
        }
        if requested != self.requested || self.swapchain.is_none() {
            let caps = self.device.capabilities()?;
            // On Android the surface can still report the old producer buffer
            // dimensions after the View has rotated. Size the new buffers from the View.
            let extent = if !cfg!(target_os = "android")
                && caps.current_extent.width != u32::MAX
                && caps.current_extent.height != u32::MAX
            {
                caps.current_extent
            } else {
                vk::Extent2D {
                    width: requested[0]
                        .clamp(caps.min_image_extent.width, caps.max_image_extent.width),
                    height: requested[1]
                        .clamp(caps.min_image_extent.height, caps.max_image_extent.height),
                }
            };
            if extent.width == 0 || extent.height == 0 {
                return Ok(None);
            }
            if self.swapchain.is_some() {
                self.device.idle()?;
            }
            self.swapchain = None;
            match Swapchain::new(self.device.clone(), &self.layout, extent, caps) {
                Ok(swapchain) => {
                    self.swapchain = Some(swapchain);
                    self.requested = requested;
                }
                Err(vk::Result::ERROR_OUT_OF_DATE_KHR) => return Ok(None),
                Err(error) => return Err(error),
            }
            self.pending = true;
        }
        Ok(self
            .swapchain
            .as_ref()
            .map(|swap| [swap.extent.width, swap.extent.height]))
    }

    pub fn invalidate(&mut self, damage: Rect) {
        if let Some(swap) = self.swapchain.as_mut()
            && let Some(damage) = frame_rect(swap.extent).intersection(damage)
        {
            for image in &mut swap.images {
                image.damage = Some(image.damage.map_or(damage, |old| old.union(damage)));
            }
            self.pending = true;
        }
    }

    pub fn pending(&self) -> bool {
        self.pending
    }

    /// Return true when the host should schedule another display callback.
    pub fn paint(
        &mut self,
        atlas: &mut Atlas,
        clear: [f32; 4],
        draw: impl FnOnce(&mut Batch<'_>, Rect),
    ) -> Result<bool, vk::Result> {
        if !self.pending {
            return Ok(false);
        }
        let Some(swap) = self.swapchain.as_mut() else {
            return Ok(true);
        };
        let flight = &mut self.flights[self.next];
        if !flight.ready()? {
            return Ok(true);
        }
        let (index, suboptimal) = match unsafe {
            self.device.swapchain.acquire_next_image(
                swap.raw,
                0,
                flight.available,
                vk::Fence::null(),
            )
        } {
            Ok(result) => result,
            Err(vk::Result::NOT_READY | vk::Result::TIMEOUT) => return Ok(true),
            Err(vk::Result::ERROR_OUT_OF_DATE_KHR) => {
                self.requested = [0; 2];
                return Ok(true);
            }
            Err(error) => return Err(error),
        };
        let image = &swap.images[index as usize];
        let damage = image.damage.unwrap_or_else(|| frame_rect(swap.extent));
        let rect = swapchain::scissor(damage, swap.extent);
        let instances = flight.encode(
            atlas,
            &mut self.pixels,
            Rect::new(
                rect.offset.x as f32,
                rect.offset.y as f32,
                rect.extent.width as f32,
                rect.extent.height as f32,
            ),
            draw,
        )?;
        swap.record(&self.layout, flight, index, rect, instances, clear)?;
        let raw = &self.device.raw;
        let wait = [flight.available];
        let signal = [image.presented];
        let commands = [flight.command];
        let submit = vk::SubmitInfo::default()
            .wait_semaphores(&wait)
            .signal_semaphores(&signal)
            .command_buffers(&commands)
            .wait_dst_stage_mask(&[vk::PipelineStageFlags::COLOR_ATTACHMENT_OUTPUT]);
        unsafe {
            raw.reset_fences(&[flight.fence])?;
            raw.queue_submit(self.device.queue, &[submit], flight.fence)?;
        }
        self.next = (self.next + 1) % self.flights.len();
        let swaps = [swap.raw];
        let indices = [index];
        // The acquired image is repaired relative to its own old contents.
        // Present the complete buffer so the compositor uses this frame at every pixel.
        let present = vk::PresentInfoKHR::default()
            .swapchains(&swaps)
            .image_indices(&indices)
            .wait_semaphores(&signal);
        match unsafe {
            self.device
                .swapchain
                .queue_present(self.device.queue, &present)
        } {
            Ok(inexact) => {
                let image = &mut swap.images[index as usize];
                image.damage = None;
                image.initialized = true;
                self.pending = false;
                if suboptimal || inexact {
                    log::trace!("Vulkan presented a suboptimal swapchain");
                }
                Ok(false)
            }
            Err(vk::Result::ERROR_OUT_OF_DATE_KHR) => {
                self.requested = [0; 2];
                Ok(true)
            }
            Err(error) => Err(error),
        }
    }
}

impl Drop for Graphics {
    fn drop(&mut self) {
        let _ = self.device.idle();
    }
}
