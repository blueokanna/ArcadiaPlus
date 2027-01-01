use ash::{Entry, Instance, vk};

#[derive(Clone, Copy)]
pub enum Target {
    #[cfg(target_os = "android")]
    Android(std::ptr::NonNull<std::ffi::c_void>),
    #[cfg(target_os = "ios")]
    Metal(std::ptr::NonNull<std::ffi::c_void>),
    #[cfg(target_env = "ohos")]
    Harmony(std::ptr::NonNull<std::ffi::c_void>),
    #[cfg(feature = "desktop")]
    Desktop(
        winit::raw_window_handle::RawDisplayHandle,
        winit::raw_window_handle::RawWindowHandle,
    ),
}

impl Target {
    pub(super) fn extensions(self) -> Result<Vec<*const std::ffi::c_char>, vk::Result> {
        match self {
            #[cfg(target_os = "android")]
            Self::Android(_) => Ok(vec![
                ash::khr::surface::NAME.as_ptr(),
                ash::khr::android_surface::NAME.as_ptr(),
            ]),
            #[cfg(target_os = "ios")]
            Self::Metal(_) => Ok(vec![
                ash::khr::surface::NAME.as_ptr(),
                ash::ext::metal_surface::NAME.as_ptr(),
            ]),
            #[cfg(target_env = "ohos")]
            Self::Harmony(_) => Ok(vec![
                ash::khr::surface::NAME.as_ptr(),
                c"VK_OHOS_surface".as_ptr(),
            ]),
            #[cfg(feature = "desktop")]
            Self::Desktop(display, _) => {
                ash_window::enumerate_required_extensions(display).map(<[_]>::to_vec)
            }
        }
    }

    /// The host keeps the raw platform window alive until the surface is destroyed.
    pub(super) unsafe fn create(
        self,
        entry: &Entry,
        instance: &Instance,
    ) -> Result<vk::SurfaceKHR, vk::Result> {
        unsafe {
            match self {
                #[cfg(target_os = "android")]
                Self::Android(window) => ash::khr::android_surface::Instance::new(entry, instance)
                    .create_android_surface(
                        &vk::AndroidSurfaceCreateInfoKHR::default().window(window.as_ptr().cast()),
                        None,
                    ),
                #[cfg(target_os = "ios")]
                Self::Metal(layer) => ash::ext::metal_surface::Instance::new(entry, instance)
                    .create_metal_surface(
                        &vk::MetalSurfaceCreateInfoEXT::default().layer(layer.as_ptr()),
                        None,
                    ),
                #[cfg(target_env = "ohos")]
                Self::Harmony(window) => create_harmony_surface(entry, instance, window),
                #[cfg(feature = "desktop")]
                Self::Desktop(display, window) => {
                    ash_window::create_surface(entry, instance, display, window, None)
                }
            }
        }
    }
}

#[cfg(target_env = "ohos")]
unsafe fn create_harmony_surface(
    entry: &Entry,
    instance: &Instance,
    window: std::ptr::NonNull<std::ffi::c_void>,
) -> Result<vk::SurfaceKHR, vk::Result> {
    use std::ffi::c_void;
    // ABI from the HarmonyOS NDK vulkan_ohos.h. The loader enables this extension
    // on the instance before we resolve its entry point.
    #[repr(C)]
    struct CreateInfo {
        structure_type: vk::StructureType,
        next: *const c_void,
        flags: vk::Flags,
        window: *mut c_void,
    }
    type CreateSurface = unsafe extern "system" fn(
        vk::Instance,
        *const CreateInfo,
        *const vk::AllocationCallbacks<'_>,
        *mut vk::SurfaceKHR,
    ) -> vk::Result;
    let function =
        unsafe { entry.get_instance_proc_addr(instance.handle(), c"vkCreateSurfaceOHOS".as_ptr()) }
            .ok_or(vk::Result::ERROR_EXTENSION_NOT_PRESENT)?;
    let create =
        unsafe { std::mem::transmute::<unsafe extern "system" fn(), CreateSurface>(function) };
    let info = CreateInfo {
        structure_type: vk::StructureType::from_raw(1_000_685_000),
        next: std::ptr::null(),
        flags: 0,
        window: window.as_ptr(),
    };
    let mut surface = vk::SurfaceKHR::null();
    unsafe { create(instance.handle(), &info, std::ptr::null(), &mut surface) }.result()?;
    Ok(surface)
}

pub(super) fn load() -> Result<Entry, String> {
    #[cfg(any(target_os = "ios", target_os = "macos"))]
    {
        unsafe extern "system" {
            fn vkGetInstanceProcAddr(
                instance: vk::Instance,
                name: *const std::ffi::c_char,
            ) -> vk::PFN_vkVoidFunction;
        }
        Ok(unsafe {
            Entry::from_static_fn(ash::StaticFn {
                get_instance_proc_addr: vkGetInstanceProcAddr,
            })
        })
    }
    #[cfg(target_env = "ohos")]
    {
        unsafe { Entry::load_from("libvulkan.so") }.map_err(|error| error.to_string())
    }
    #[cfg(not(any(target_os = "ios", target_os = "macos", target_env = "ohos")))]
    {
        unsafe { Entry::load() }.map_err(|error| error.to_string())
    }
}
