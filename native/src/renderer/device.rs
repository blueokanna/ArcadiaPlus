use ash::{Entry, Instance, vk};
use std::ffi::CStr;
use std::mem::size_of;
use std::ptr::NonNull;
use std::rc::Rc;
use std::sync::Arc;

use super::batch::{Atlas, Batch, MAX_ATLAS_WORDS, MAX_SHAPES, Primitive, Primitives, Rect};
use super::surface::{self, Target};

struct InstanceOwner {
    _entry: Entry,
    raw: Instance,
    loader: ash::khr::surface::Instance,
    surface: vk::SurfaceKHR,
}

impl Drop for InstanceOwner {
    fn drop(&mut self) {
        unsafe {
            self.loader.destroy_surface(self.surface, None);
            self.raw.destroy_instance(None);
        }
    }
}

pub struct Device {
    instance: InstanceOwner,
    pub raw: ash::Device,
    pub swapchain: ash::khr::swapchain::Device,
    pub queue: vk::Queue,
    pub queue_family: u32,
    pub physical: vk::PhysicalDevice,
    memory: vk::PhysicalDeviceMemoryProperties,
}

impl Device {
    pub unsafe fn open(target: Target) -> Result<Arc<Self>, String> {
        let entry = surface::load().map_err(|error| format!("Load Vulkan: {error}"))?;
        let instance_extensions = unsafe { entry.enumerate_instance_extension_properties(None) }
            .map_err(|error| error.to_string())?;
        let mut extensions = target.extensions().map_err(|error| error.to_string())?;
        let portability = supports(
            &instance_extensions,
            ash::khr::portability_enumeration::NAME,
        );
        if portability {
            extensions.push(ash::khr::portability_enumeration::NAME.as_ptr());
        }
        let api_version = unsafe { entry.try_enumerate_instance_version() }
            .ok()
            .flatten()
            .unwrap_or(vk::API_VERSION_1_0)
            .min(vk::API_VERSION_1_1);
        if api_version == vk::API_VERSION_1_0
            && supports(
                &instance_extensions,
                ash::khr::get_physical_device_properties2::NAME,
            )
        {
            extensions.push(ash::khr::get_physical_device_properties2::NAME.as_ptr());
        }
        let application = vk::ApplicationInfo::default()
            .application_name(c"ArcadiaPro")
            .engine_name(c"ArcadiaPro")
            .api_version(api_version);
        let mut create = vk::InstanceCreateInfo::default()
            .application_info(&application)
            .enabled_extension_names(&extensions);
        if portability {
            create.flags |= vk::InstanceCreateFlags::ENUMERATE_PORTABILITY_KHR;
        }
        let raw = unsafe { entry.create_instance(&create, None) }
            .map_err(|error| format!("Create Vulkan instance: {error}"))?;
        let window = match unsafe { target.create(&entry, &raw) } {
            Ok(window) => window,
            Err(error) => {
                unsafe { raw.destroy_instance(None) };
                return Err(format!("Create Vulkan surface: {error}"));
            }
        };
        let instance = InstanceOwner {
            loader: ash::khr::surface::Instance::new(&entry, &raw),
            _entry: entry,
            raw,
            surface: window,
        };
        Self::select(instance)
            .map(Arc::new)
            .map_err(|error| format!("Open Vulkan device: {error}"))
    }

    fn select(instance: InstanceOwner) -> Result<Self, vk::Result> {
        let mut candidates = Vec::new();
        for physical in unsafe { instance.raw.enumerate_physical_devices() }? {
            let extensions =
                unsafe { instance.raw.enumerate_device_extension_properties(physical) }?;
            if !supports(&extensions, ash::khr::swapchain::NAME) {
                continue;
            }
            let properties = unsafe { instance.raw.get_physical_device_properties(physical) };
            if properties.device_type == vk::PhysicalDeviceType::CPU {
                continue;
            }
            let families = unsafe {
                instance
                    .raw
                    .get_physical_device_queue_family_properties(physical)
            };
            for (index, family) in families.iter().enumerate() {
                let index = index as u32;
                if family.queue_count != 0
                    && family.queue_flags.contains(vk::QueueFlags::GRAPHICS)
                    && unsafe {
                        instance.loader.get_physical_device_surface_support(
                            physical,
                            index,
                            instance.surface,
                        )
                    }?
                {
                    let priority = match properties.device_type {
                        vk::PhysicalDeviceType::INTEGRATED_GPU => 3,
                        vk::PhysicalDeviceType::DISCRETE_GPU => 2,
                        _ => 1,
                    };
                    candidates.push((priority, physical, index, extensions));
                    break;
                }
            }
        }
        candidates.sort_by_key(|item| std::cmp::Reverse(item.0));
        let mut failure = vk::Result::ERROR_FEATURE_NOT_PRESENT;
        for (_, physical, queue_family, available) in candidates {
            let mut extensions = vec![ash::khr::swapchain::NAME.as_ptr()];
            if supports(&available, ash::khr::portability_subset::NAME) {
                extensions.push(ash::khr::portability_subset::NAME.as_ptr());
            }
            let queues = [vk::DeviceQueueCreateInfo::default()
                .queue_family_index(queue_family)
                .queue_priorities(&[1.0])];
            let create = vk::DeviceCreateInfo::default()
                .queue_create_infos(&queues)
                .enabled_extension_names(&extensions);
            match unsafe { instance.raw.create_device(physical, &create, None) } {
                Ok(raw) => {
                    let swapchain = ash::khr::swapchain::Device::new(&instance.raw, &raw);
                    let queue = unsafe { raw.get_device_queue(queue_family, 0) };
                    let memory =
                        unsafe { instance.raw.get_physical_device_memory_properties(physical) };
                    return Ok(Self {
                        instance,
                        raw,
                        swapchain,
                        queue,
                        queue_family,
                        physical,
                        memory,
                    });
                }
                Err(error) => failure = error,
            }
        }
        Err(failure)
    }

    pub fn idle(&self) -> Result<(), vk::Result> {
        unsafe { self.raw.device_wait_idle() }
    }

    #[cfg(feature = "desktop")]
    pub fn adapter_name(&self) -> String {
        let properties = unsafe {
            self.instance
                .raw
                .get_physical_device_properties(self.physical)
        };
        properties
            .device_name_as_c_str()
            .ok()
            .map_or_else(String::new, |name| name.to_string_lossy().into_owned())
    }
    pub fn surface(&self) -> vk::SurfaceKHR {
        self.instance.surface
    }

    pub fn capabilities(&self) -> Result<vk::SurfaceCapabilitiesKHR, vk::Result> {
        unsafe {
            self.instance
                .loader
                .get_physical_device_surface_capabilities(self.physical, self.surface())
        }
    }

    pub fn formats(&self) -> Result<Vec<vk::SurfaceFormatKHR>, vk::Result> {
        unsafe {
            self.instance
                .loader
                .get_physical_device_surface_formats(self.physical, self.surface())
        }
    }
}

impl Drop for Device {
    fn drop(&mut self) {
        unsafe { self.raw.destroy_device(None) };
    }
}

fn supports(extensions: &[vk::ExtensionProperties], name: &CStr) -> bool {
    extensions.iter().any(|item| {
        item.extension_name_as_c_str()
            .is_ok_and(|available| name == available)
    })
}

pub struct Upload {
    device: Arc<Device>,
    buffer: vk::Buffer,
    memory: vk::DeviceMemory,
    mapped: Option<NonNull<u8>>,
    bytes: usize,
}

impl Upload {
    fn new(device: Arc<Device>, bytes: usize) -> Result<Self, vk::Result> {
        let buffer_info = vk::BufferCreateInfo::default()
            .size(bytes as u64)
            .usage(vk::BufferUsageFlags::STORAGE_BUFFER);
        let buffer = unsafe { device.raw.create_buffer(&buffer_info, None) }?;
        let mut upload = Self {
            device,
            buffer,
            memory: vk::DeviceMemory::null(),
            mapped: None,
            bytes,
        };
        let raw = &upload.device.raw;
        let requirements = unsafe { raw.get_buffer_memory_requirements(buffer) };
        let flags = vk::MemoryPropertyFlags::HOST_VISIBLE | vk::MemoryPropertyFlags::HOST_COHERENT;
        let index = (0..upload.device.memory.memory_type_count)
            .find(|&index| {
                requirements.memory_type_bits & (1 << index) != 0
                    && upload.device.memory.memory_types[index as usize]
                        .property_flags
                        .contains(flags)
            })
            .ok_or(vk::Result::ERROR_FEATURE_NOT_PRESENT)?;
        let info = vk::MemoryAllocateInfo::default()
            .allocation_size(requirements.size)
            .memory_type_index(index);
        upload.memory = unsafe { raw.allocate_memory(&info, None) }?;
        unsafe { raw.bind_buffer_memory(buffer, upload.memory, 0) }?;
        upload.mapped = NonNull::new(
            unsafe { raw.map_memory(upload.memory, 0, bytes as u64, vk::MemoryMapFlags::empty()) }?
                .cast(),
        );
        if upload.mapped.is_none() {
            return Err(vk::Result::ERROR_MEMORY_MAP_FAILED);
        }
        Ok(upload)
    }

    fn write(&self, offset: usize, data: &[u8]) -> Result<(), vk::Result> {
        if offset > self.bytes || data.len() > self.bytes - offset {
            return Err(vk::Result::ERROR_OUT_OF_HOST_MEMORY);
        }
        let pointer = self.mapped.ok_or(vk::Result::ERROR_MEMORY_MAP_FAILED)?;
        unsafe {
            std::ptr::copy_nonoverlapping(data.as_ptr(), pointer.as_ptr().add(offset), data.len())
        };
        Ok(())
    }

    fn descriptor(&self) -> [vk::DescriptorBufferInfo; 1] {
        [vk::DescriptorBufferInfo::default()
            .buffer(self.buffer)
            .range(self.bytes as u64)]
    }

    fn replacement(&self, needed: usize, limit: usize) -> Result<Option<Self>, vk::Result> {
        if needed <= self.bytes {
            return Ok(None);
        }
        let Some(bytes) = upload_capacity(needed, limit) else {
            return Err(vk::Result::ERROR_OUT_OF_HOST_MEMORY);
        };
        Self::new(self.device.clone(), bytes).map(Some)
    }
}

const INITIAL_UPLOAD_BYTES: usize = 4096;

fn upload_capacity(needed: usize, limit: usize) -> Option<usize> {
    if needed > limit || limit == 0 {
        return None;
    }
    Some(
        needed
            .max(INITIAL_UPLOAD_BYTES)
            .checked_next_power_of_two()
            .unwrap_or(limit)
            .min(limit),
    )
}

impl Drop for Upload {
    fn drop(&mut self) {
        let raw = &self.device.raw;
        unsafe {
            if self.mapped.is_some() {
                raw.unmap_memory(self.memory);
            }
            raw.destroy_buffer(self.buffer, None);
            raw.free_memory(self.memory, None);
        }
    }
}

pub struct AtlasUpload {
    buffer: Rc<Upload>,
    generation: u64,
    written: usize,
}

impl AtlasUpload {
    pub fn new(device: Arc<Device>) -> Result<Self, vk::Result> {
        Ok(Self {
            buffer: Rc::new(Upload::new(device, INITIAL_UPLOAD_BYTES)?),
            generation: 0,
            written: 0,
        })
    }

    fn sync(&mut self, atlas: &Atlas) -> Result<(), vk::Result> {
        let data = bytemuck::cast_slice(&atlas.words);
        let limit = MAX_ATLAS_WORDS * size_of::<u32>();
        let start = if atlas.generation != self.generation || data.len() < self.written {
            let bytes =
                upload_capacity(data.len(), limit).ok_or(vk::Result::ERROR_OUT_OF_HOST_MEMORY)?;
            // A flight owns its atlas allocation until that flight's fence signals.
            self.buffer = Rc::new(Upload::new(self.buffer.device.clone(), bytes)?);
            0
        } else if let Some(buffer) = self.buffer.replacement(data.len(), limit)? {
            self.buffer = Rc::new(buffer);
            0
        } else {
            self.written
        };
        // In-flight shaders only read words below the previous high-water mark.
        self.buffer.write(start, &data[start..])?;
        self.written = data.len();
        self.generation = atlas.generation;
        Ok(())
    }
}

struct MappedPrimitives<'a> {
    upload: &'a mut Upload,
    count: usize,
    replaced: bool,
    error: Option<vk::Result>,
}

impl MappedPrimitives<'_> {
    fn append(&mut self, primitive: Primitive) -> Result<(), vk::Result> {
        let stride = size_of::<Primitive>();
        let offset = self.count * stride;
        if let Some(grown) = self
            .upload
            .replacement(offset + stride, MAX_SHAPES * stride)?
        {
            let source = self
                .upload
                .mapped
                .ok_or(vk::Result::ERROR_MEMORY_MAP_FAILED)?;
            let target = grown.mapped.ok_or(vk::Result::ERROR_MEMORY_MAP_FAILED)?;
            // The owning flight has completed, and the prefix was written by this encoder.
            unsafe { std::ptr::copy_nonoverlapping(source.as_ptr(), target.as_ptr(), offset) };
            *self.upload = grown;
            self.replaced = true;
        }
        let mapped = self
            .upload
            .mapped
            .ok_or(vk::Result::ERROR_MEMORY_MAP_FAILED)?;
        // vkMapMemory at offset zero supplies alignment for Primitive.
        unsafe {
            mapped
                .cast::<Primitive>()
                .as_ptr()
                .add(self.count)
                .write(primitive)
        };
        self.count += 1;
        Ok(())
    }
}

impl Primitives for MappedPrimitives<'_> {
    fn clear(&mut self) {
        self.count = 0;
    }

    fn push(&mut self, primitive: Primitive) {
        if self.count < MAX_SHAPES && self.error.is_none() {
            self.error = self.append(primitive).err();
        }
    }
}

pub struct Flight {
    device: Arc<Device>,
    pub command: vk::CommandBuffer,
    pub available: vk::Semaphore,
    pub fence: vk::Fence,
    pub descriptor: vk::DescriptorSet,
    commands: vk::CommandPool,
    descriptors: vk::DescriptorPool,
    shapes: Upload,
    pixels: Rc<Upload>,
}

impl Flight {
    pub fn new(
        device: Arc<Device>,
        layout: vk::DescriptorSetLayout,
        atlas: &AtlasUpload,
    ) -> Result<Self, vk::Result> {
        let shapes = Upload::new(device.clone(), INITIAL_UPLOAD_BYTES)?;
        let mut frame = Self {
            device,
            shapes,
            pixels: atlas.buffer.clone(),
            command: vk::CommandBuffer::null(),
            available: vk::Semaphore::null(),
            fence: vk::Fence::null(),
            descriptor: vk::DescriptorSet::null(),
            commands: vk::CommandPool::null(),
            descriptors: vk::DescriptorPool::null(),
        };
        let raw = &frame.device.raw;
        let commands = vk::CommandPoolCreateInfo::default()
            .queue_family_index(frame.device.queue_family)
            .flags(vk::CommandPoolCreateFlags::TRANSIENT);
        frame.commands = unsafe { raw.create_command_pool(&commands, None) }?;
        frame.command = unsafe {
            raw.allocate_command_buffers(
                &vk::CommandBufferAllocateInfo::default()
                    .command_pool(frame.commands)
                    .command_buffer_count(1),
            )
        }?[0];
        frame.available =
            unsafe { raw.create_semaphore(&vk::SemaphoreCreateInfo::default(), None) }?;
        frame.fence = unsafe {
            raw.create_fence(
                &vk::FenceCreateInfo::default().flags(vk::FenceCreateFlags::SIGNALED),
                None,
            )
        }?;
        let sizes = [vk::DescriptorPoolSize::default()
            .ty(vk::DescriptorType::STORAGE_BUFFER)
            .descriptor_count(2)];
        let pool = vk::DescriptorPoolCreateInfo::default()
            .max_sets(1)
            .pool_sizes(&sizes);
        frame.descriptors = unsafe { raw.create_descriptor_pool(&pool, None) }?;
        let layouts = [layout];
        let allocation = vk::DescriptorSetAllocateInfo::default()
            .descriptor_pool(frame.descriptors)
            .set_layouts(&layouts);
        frame.descriptor = unsafe { raw.allocate_descriptor_sets(&allocation) }?[0];
        frame.bind_uploads();
        Ok(frame)
    }

    fn bind_uploads(&self) {
        let buffers = [self.shapes.descriptor(), self.pixels.descriptor()];
        let writes = [0, 1].map(|index| {
            vk::WriteDescriptorSet::default()
                .dst_set(self.descriptor)
                .dst_binding(index)
                .descriptor_type(vk::DescriptorType::STORAGE_BUFFER)
                .buffer_info(&buffers[index as usize])
        });
        unsafe { self.device.raw.update_descriptor_sets(&writes, &[]) };
    }

    pub fn ready(&self) -> Result<bool, vk::Result> {
        unsafe { self.device.raw.get_fence_status(self.fence) }
    }

    pub fn encode(
        &mut self,
        atlas: &mut Atlas,
        pixels: &mut AtlasUpload,
        damage: Rect,
        draw: impl FnOnce(&mut Batch<'_>, Rect),
    ) -> Result<u32, vk::Result> {
        unsafe {
            self.device
                .raw
                .reset_command_pool(self.commands, vk::CommandPoolResetFlags::empty())?;
        }
        let mut output = MappedPrimitives {
            upload: &mut self.shapes,
            count: 0,
            replaced: false,
            error: None,
        };
        draw(&mut Batch::new(atlas, &mut output, damage), damage);
        let count = output.error.map_or(Ok(output.count as u32), Err)?;
        pixels.sync(atlas)?;
        if output.replaced || !Rc::ptr_eq(&self.pixels, &pixels.buffer) {
            self.pixels = pixels.buffer.clone();
            self.bind_uploads();
        }
        Ok(count)
    }
}

impl Drop for Flight {
    fn drop(&mut self) {
        let raw = &self.device.raw;
        unsafe {
            raw.destroy_descriptor_pool(self.descriptors, None);
            raw.destroy_fence(self.fence, None);
            raw.destroy_semaphore(self.available, None);
            raw.destroy_command_pool(self.commands, None);
        }
    }
}
