use std::io::Cursor;
use std::sync::Arc;

use ash::vk;

use super::batch::Rect;
use super::device::{Device, Flight};

pub struct Layout {
    device: Arc<Device>,
    pub descriptors: vk::DescriptorSetLayout,
    pipeline: vk::PipelineLayout,
}

impl Layout {
    pub fn new(device: Arc<Device>) -> Result<Self, vk::Result> {
        let stages = vk::ShaderStageFlags::VERTEX | vk::ShaderStageFlags::FRAGMENT;
        let bindings = [0, 1].map(|index| {
            vk::DescriptorSetLayoutBinding::default()
                .binding(index)
                .descriptor_type(vk::DescriptorType::STORAGE_BUFFER)
                .descriptor_count(1)
                .stage_flags(stages)
        });
        let descriptors = unsafe {
            device.raw.create_descriptor_set_layout(
                &vk::DescriptorSetLayoutCreateInfo::default().bindings(&bindings),
                None,
            )
        }?;
        let mut layout = Self {
            device,
            descriptors,
            pipeline: vk::PipelineLayout::null(),
        };
        let ranges = [vk::PushConstantRange::default()
            .stage_flags(stages)
            .offset(0)
            .size(12)];
        let sets = [descriptors];
        let create = vk::PipelineLayoutCreateInfo::default()
            .set_layouts(&sets)
            .push_constant_ranges(&ranges);
        layout.pipeline = unsafe { layout.device.raw.create_pipeline_layout(&create, None) }?;
        Ok(layout)
    }
}

impl Drop for Layout {
    fn drop(&mut self) {
        unsafe {
            self.device.raw.destroy_pipeline_layout(self.pipeline, None);
            self.device
                .raw
                .destroy_descriptor_set_layout(self.descriptors, None);
        }
    }
}

pub struct Image {
    image: vk::Image,
    view: vk::ImageView,
    framebuffer: vk::Framebuffer,
    pub presented: vk::Semaphore,
    pub initialized: bool,
    pub damage: Option<Rect>,
}

pub struct Swapchain {
    device: Arc<Device>,
    pub raw: vk::SwapchainKHR,
    pub extent: vk::Extent2D,
    pub images: Vec<Image>,
    pass: vk::RenderPass,
    pipeline: vk::Pipeline,
    srgb: bool,
}

pub fn frame_rect(extent: vk::Extent2D) -> Rect {
    Rect::new(0.0, 0.0, extent.width as f32, extent.height as f32)
}

pub fn scissor(rect: Rect, extent: vk::Extent2D) -> vk::Rect2D {
    let x = rect.x.floor().max(0.0) as u32;
    let y = rect.y.floor().max(0.0) as u32;
    vk::Rect2D {
        offset: vk::Offset2D {
            x: x as i32,
            y: y as i32,
        },
        extent: vk::Extent2D {
            width: (rect.right().ceil() as u32)
                .min(extent.width)
                .saturating_sub(x),
            height: (rect.bottom().ceil() as u32)
                .min(extent.height)
                .saturating_sub(y),
        },
    }
}

fn surface_format(formats: &[vk::SurfaceFormatKHR]) -> Result<vk::SurfaceFormatKHR, vk::Result> {
    for format in [
        vk::Format::B8G8R8A8_SRGB,
        vk::Format::R8G8B8A8_SRGB,
        vk::Format::B8G8R8A8_UNORM,
        vk::Format::R8G8B8A8_UNORM,
    ] {
        if formats.iter().any(|candidate| {
            (candidate.format == format || candidate.format == vk::Format::UNDEFINED)
                && candidate.color_space == vk::ColorSpaceKHR::SRGB_NONLINEAR
        }) {
            return Ok(vk::SurfaceFormatKHR {
                format,
                color_space: vk::ColorSpaceKHR::SRGB_NONLINEAR,
            });
        }
    }
    Err(vk::Result::ERROR_FORMAT_NOT_SUPPORTED)
}

impl Swapchain {
    pub fn new(
        device: Arc<Device>,
        layout: &Layout,
        extent: vk::Extent2D,
        capabilities: vk::SurfaceCapabilitiesKHR,
    ) -> Result<Self, vk::Result> {
        if !capabilities
            .supported_usage_flags
            .contains(vk::ImageUsageFlags::COLOR_ATTACHMENT)
        {
            return Err(vk::Result::ERROR_FORMAT_NOT_SUPPORTED);
        }
        let format = surface_format(&device.formats()?)?;
        let alpha = [
            vk::CompositeAlphaFlagsKHR::OPAQUE,
            vk::CompositeAlphaFlagsKHR::INHERIT,
            vk::CompositeAlphaFlagsKHR::PRE_MULTIPLIED,
            vk::CompositeAlphaFlagsKHR::POST_MULTIPLIED,
        ]
        .into_iter()
        .find(|&mode| capabilities.supported_composite_alpha.contains(mode))
        .ok_or(vk::Result::ERROR_FEATURE_NOT_PRESENT)?;
        let count = capabilities.min_image_count.saturating_add(1).min(
            if capabilities.max_image_count == 0 {
                u32::MAX
            } else {
                capabilities.max_image_count
            },
        );
        let transform = if capabilities
            .supported_transforms
            .contains(vk::SurfaceTransformFlagsKHR::IDENTITY)
        {
            vk::SurfaceTransformFlagsKHR::IDENTITY
        } else {
            capabilities.current_transform
        };
        let create = vk::SwapchainCreateInfoKHR::default()
            .surface(device.surface())
            .min_image_count(count)
            .image_format(format.format)
            .image_color_space(format.color_space)
            .image_extent(extent)
            .image_array_layers(1)
            .image_usage(vk::ImageUsageFlags::COLOR_ATTACHMENT)
            .image_sharing_mode(vk::SharingMode::EXCLUSIVE)
            .pre_transform(transform)
            .composite_alpha(alpha)
            .present_mode(vk::PresentModeKHR::FIFO)
            .clipped(false);
        let raw = unsafe { device.swapchain.create_swapchain(&create, None) }?;
        let mut swapchain = Self {
            device,
            raw,
            extent,
            images: Vec::new(),
            pass: vk::RenderPass::null(),
            pipeline: vk::Pipeline::null(),
            srgb: matches!(
                format.format,
                vk::Format::B8G8R8A8_SRGB | vk::Format::R8G8B8A8_SRGB
            ),
        };
        let raw = &swapchain.device.raw;
        let attachments = [vk::AttachmentDescription::default()
            .format(format.format)
            .samples(vk::SampleCountFlags::TYPE_1)
            .load_op(vk::AttachmentLoadOp::LOAD)
            .store_op(vk::AttachmentStoreOp::STORE)
            .initial_layout(vk::ImageLayout::COLOR_ATTACHMENT_OPTIMAL)
            .final_layout(vk::ImageLayout::PRESENT_SRC_KHR)];
        let color = [vk::AttachmentReference::default()
            .attachment(0)
            .layout(vk::ImageLayout::COLOR_ATTACHMENT_OPTIMAL)];
        let subpasses = [vk::SubpassDescription::default()
            .pipeline_bind_point(vk::PipelineBindPoint::GRAPHICS)
            .color_attachments(&color)];
        let render = vk::RenderPassCreateInfo::default()
            .attachments(&attachments)
            .subpasses(&subpasses);
        swapchain.pass = unsafe { raw.create_render_pass(&render, None) }?;
        swapchain.pipeline = build_pipeline(raw, layout.pipeline, swapchain.pass)?;
        for image in unsafe {
            swapchain
                .device
                .swapchain
                .get_swapchain_images(swapchain.raw)
        }? {
            swapchain.images.push(Image {
                image,
                view: vk::ImageView::null(),
                framebuffer: vk::Framebuffer::null(),
                presented: vk::Semaphore::null(),
                initialized: false,
                damage: Some(frame_rect(extent)),
            });
            let image = swapchain
                .images
                .last_mut()
                .expect("just pushed a swapchain image");
            let create = vk::ImageViewCreateInfo::default()
                .image(image.image)
                .view_type(vk::ImageViewType::TYPE_2D)
                .format(format.format)
                .subresource_range(color_range());
            image.view = unsafe { raw.create_image_view(&create, None) }?;
            let attachments = [image.view];
            let framebuffer = vk::FramebufferCreateInfo::default()
                .render_pass(swapchain.pass)
                .attachments(&attachments)
                .width(extent.width)
                .height(extent.height)
                .layers(1);
            image.framebuffer = unsafe { raw.create_framebuffer(&framebuffer, None) }?;
            image.presented =
                unsafe { raw.create_semaphore(&vk::SemaphoreCreateInfo::default(), None) }?;
        }
        Ok(swapchain)
    }

    pub fn record(
        &self,
        layout: &Layout,
        flight: &Flight,
        index: u32,
        damage: Option<vk::Rect2D>,
        instances: u32,
        mut clear: [f32; 4],
    ) -> Result<(), vk::Result> {
        let raw = &self.device.raw;
        let command = flight.command;
        let image = &self.images[index as usize];
        unsafe {
            raw.begin_command_buffer(
                command,
                &vk::CommandBufferBeginInfo::default()
                    .flags(vk::CommandBufferUsageFlags::ONE_TIME_SUBMIT),
            )
        }?;
        if let Some(area) = damage {
            let old_layout = if image.initialized {
                vk::ImageLayout::PRESENT_SRC_KHR
            } else {
                vk::ImageLayout::UNDEFINED
            };
            let barrier = vk::ImageMemoryBarrier::default()
                .image(image.image)
                .old_layout(old_layout)
                .new_layout(vk::ImageLayout::COLOR_ATTACHMENT_OPTIMAL)
                .dst_access_mask(
                    vk::AccessFlags::COLOR_ATTACHMENT_READ
                        | vk::AccessFlags::COLOR_ATTACHMENT_WRITE,
                )
                .src_queue_family_index(vk::QUEUE_FAMILY_IGNORED)
                .dst_queue_family_index(vk::QUEUE_FAMILY_IGNORED)
                .subresource_range(color_range());
            let render = vk::RenderPassBeginInfo::default()
                .render_pass(self.pass)
                .framebuffer(image.framebuffer)
                .render_area(area);
            if self.srgb {
                for value in &mut clear[..3] {
                    *value = if *value <= 0.04045 {
                        *value / 12.92
                    } else {
                        ((*value + 0.055) / 1.055).powf(2.4)
                    };
                }
            }
            let attachments = [vk::ClearAttachment::default()
                .aspect_mask(vk::ImageAspectFlags::COLOR)
                .color_attachment(0)
                .clear_value(vk::ClearValue {
                    color: vk::ClearColorValue { float32: clear },
                })];
            let clear_rects = [vk::ClearRect::default().rect(area).layer_count(1)];
            let viewport = vk::Viewport::default()
                .width(self.extent.width as f32)
                .height(self.extent.height as f32)
                .min_depth(0.0)
                .max_depth(1.0);
            let constants = [
                f32::to_bits(viewport.width),
                f32::to_bits(viewport.height),
                u32::from(self.srgb),
            ];
            unsafe {
                raw.cmd_pipeline_barrier(
                    command,
                    vk::PipelineStageFlags::COLOR_ATTACHMENT_OUTPUT,
                    vk::PipelineStageFlags::COLOR_ATTACHMENT_OUTPUT,
                    vk::DependencyFlags::empty(),
                    &[],
                    &[],
                    &[barrier],
                );
                raw.cmd_begin_render_pass(command, &render, vk::SubpassContents::INLINE);
                raw.cmd_clear_attachments(command, &attachments, &clear_rects);
                if instances != 0 {
                    raw.cmd_bind_pipeline(command, vk::PipelineBindPoint::GRAPHICS, self.pipeline);
                    raw.cmd_set_viewport(command, 0, &[viewport]);
                    raw.cmd_set_scissor(command, 0, &[area]);
                    raw.cmd_bind_descriptor_sets(
                        command,
                        vk::PipelineBindPoint::GRAPHICS,
                        layout.pipeline,
                        0,
                        &[flight.descriptor],
                        &[],
                    );
                    raw.cmd_push_constants(
                        command,
                        layout.pipeline,
                        vk::ShaderStageFlags::VERTEX | vk::ShaderStageFlags::FRAGMENT,
                        0,
                        bytemuck::cast_slice(&constants),
                    );
                    raw.cmd_draw(command, 6, instances, 0, 0);
                }
                raw.cmd_end_render_pass(command);
            }
        }
        unsafe { raw.end_command_buffer(command) }
    }
}

impl Drop for Swapchain {
    fn drop(&mut self) {
        let raw = &self.device.raw;
        unsafe {
            for image in &self.images {
                raw.destroy_framebuffer(image.framebuffer, None);
                raw.destroy_image_view(image.view, None);
                raw.destroy_semaphore(image.presented, None);
            }
            raw.destroy_pipeline(self.pipeline, None);
            raw.destroy_render_pass(self.pass, None);
            self.device.swapchain.destroy_swapchain(self.raw, None);
        }
    }
}

fn color_range() -> vk::ImageSubresourceRange {
    vk::ImageSubresourceRange::default()
        .aspect_mask(vk::ImageAspectFlags::COLOR)
        .level_count(1)
        .layer_count(1)
}

fn build_pipeline(
    raw: &ash::Device,
    layout: vk::PipelineLayout,
    pass: vk::RenderPass,
) -> Result<vk::Pipeline, vk::Result> {
    let module = |bytes: &[u8]| {
        let code = ash::util::read_spv(&mut Cursor::new(bytes))
            .map_err(|_| vk::Result::ERROR_INITIALIZATION_FAILED)?;
        unsafe {
            raw.create_shader_module(&vk::ShaderModuleCreateInfo::default().code(&code), None)
        }
    };
    let vertex = module(include_bytes!(concat!(env!("OUT_DIR"), "/vertex.spv")))?;
    let fragment = match module(include_bytes!(concat!(env!("OUT_DIR"), "/fragment.spv"))) {
        Ok(fragment) => fragment,
        Err(error) => {
            unsafe { raw.destroy_shader_module(vertex, None) };
            return Err(error);
        }
    };
    let stages = [
        vk::PipelineShaderStageCreateInfo::default()
            .stage(vk::ShaderStageFlags::VERTEX)
            .module(vertex)
            .name(c"vertex"),
        vk::PipelineShaderStageCreateInfo::default()
            .stage(vk::ShaderStageFlags::FRAGMENT)
            .module(fragment)
            .name(c"fragment"),
    ];
    let vertices = vk::PipelineVertexInputStateCreateInfo::default();
    let assembly = vk::PipelineInputAssemblyStateCreateInfo::default()
        .topology(vk::PrimitiveTopology::TRIANGLE_LIST);
    let viewport = vk::PipelineViewportStateCreateInfo::default()
        .viewport_count(1)
        .scissor_count(1);
    let raster = vk::PipelineRasterizationStateCreateInfo::default()
        .polygon_mode(vk::PolygonMode::FILL)
        .line_width(1.0);
    let multisampling = vk::PipelineMultisampleStateCreateInfo::default()
        .rasterization_samples(vk::SampleCountFlags::TYPE_1);
    let blend = [vk::PipelineColorBlendAttachmentState::default()
        .blend_enable(true)
        .color_write_mask(vk::ColorComponentFlags::RGBA)
        .src_color_blend_factor(vk::BlendFactor::SRC_ALPHA)
        .dst_color_blend_factor(vk::BlendFactor::ONE_MINUS_SRC_ALPHA)
        .src_alpha_blend_factor(vk::BlendFactor::ONE)
        .dst_alpha_blend_factor(vk::BlendFactor::ONE_MINUS_SRC_ALPHA)];
    let color = vk::PipelineColorBlendStateCreateInfo::default().attachments(&blend);
    let dynamic = vk::PipelineDynamicStateCreateInfo::default()
        .dynamic_states(&[vk::DynamicState::VIEWPORT, vk::DynamicState::SCISSOR]);
    let create = vk::GraphicsPipelineCreateInfo::default()
        .stages(&stages)
        .vertex_input_state(&vertices)
        .input_assembly_state(&assembly)
        .viewport_state(&viewport)
        .rasterization_state(&raster)
        .multisample_state(&multisampling)
        .color_blend_state(&color)
        .dynamic_state(&dynamic)
        .layout(layout)
        .render_pass(pass);
    let result =
        unsafe { raw.create_graphics_pipelines(vk::PipelineCache::null(), &[create], None) };
    unsafe {
        raw.destroy_shader_module(fragment, None);
        raw.destroy_shader_module(vertex, None);
    }
    match result {
        Ok(pipelines) => Ok(pipelines[0]),
        Err((pipelines, error)) => {
            for pipeline in pipelines {
                unsafe { raw.destroy_pipeline(pipeline, None) }
            }
            Err(error)
        }
    }
}
