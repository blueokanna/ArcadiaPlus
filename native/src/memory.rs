pub fn sample() -> [Option<u64>; 2] {
    let heap = rust_lib_arcadiaplus::core_heap_bytes();
    [(heap > 0).then_some(heap), resident_bytes()]
}

#[cfg(any(target_os = "linux", target_os = "android"))]
fn resident_bytes() -> Option<u64> {
    let status = std::fs::read_to_string("/proc/self/status").ok()?;
    let value = status
        .lines()
        .find_map(|line| line.strip_prefix("VmRSS:"))?;
    value
        .split_ascii_whitespace()
        .next()?
        .parse::<u64>()
        .ok()?
        .checked_mul(1024)
}

#[cfg(windows)]
fn resident_bytes() -> Option<u64> {
    #[repr(C)]
    struct Counters {
        size: u32,
        faults: u32,
        peak_working_set: usize,
        working_set: usize,
        pools: [usize; 4],
        page_file: usize,
        peak_page_file: usize,
    }
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GetCurrentProcess() -> isize;
        fn K32GetProcessMemoryInfo(process: isize, info: *mut Counters, bytes: u32) -> i32;
    }
    let mut info = std::mem::MaybeUninit::<Counters>::zeroed();
    let size = size_of::<Counters>() as u32;
    // Windows writes the complete PROCESS_MEMORY_COUNTERS structure on success.
    unsafe {
        (K32GetProcessMemoryInfo(GetCurrentProcess(), info.as_mut_ptr(), size) != 0)
            .then(|| info.assume_init().working_set as u64)
    }
}

#[cfg(any(target_os = "macos", target_os = "ios"))]
fn resident_bytes() -> Option<u64> {
    const MACH_TASK_BASIC_INFO: u32 = 20;
    unsafe extern "C" {
        static mach_task_self_: u32;
        fn task_info(task: u32, flavor: u32, info: *mut i32, count: *mut u32) -> i32;
    }
    let mut info = [0_u64; 8];
    let mut words = (size_of_val(&info) / size_of::<i32>()) as u32;
    let status = unsafe {
        task_info(
            mach_task_self_,
            MACH_TASK_BASIC_INFO,
            info.as_mut_ptr().cast(),
            &mut words,
        )
    };
    (status == 0 && words >= 4).then_some(info[1])
}

#[cfg(not(any(
    windows,
    target_os = "linux",
    target_os = "android",
    target_os = "macos",
    target_os = "ios"
)))]
fn resident_bytes() -> Option<u64> {
    None
}
