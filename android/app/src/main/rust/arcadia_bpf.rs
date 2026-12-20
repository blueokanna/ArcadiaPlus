//! Fixed Android xt_bpf IPv4 classifier. The privileged loader does not link
//! the application engine or accept paths, programs or commands over JNI.
#![cfg_attr(not(test), no_std)]

// Linux uapi bpf_insn, little-endian Android ABIs. The low nibble is dst.
#[repr(C)]
#[derive(Clone, Copy)]
struct Insn {
    code: u8,
    regs: u8,
    offset: i16,
    immediate: u32,
}

const fn insn(code: u8, regs: u8, offset: i16, immediate: u32) -> Insn {
    Insn {
        code,
        regs,
        offset,
        immediate,
    }
}

const MOV_REG: u8 = 0xbf;
const LD_ABS_WORD: u8 = 0x20;
const AND32: u8 = 0x54;
const JNE32: u8 = 0x56;
const MOV_IMM: u8 = 0xb7;
const EXIT: Insn = insn(0x95, 0, 0, 0);
const EXEMPT: [(u32, u32); 8] = [
    (0x0000_0000, 8),
    (0x0a00_0000, 8),
    (0x6440_0000, 10), // RFC 6598, including MagicDNS
    (0x7f00_0000, 8),
    (0xa9fe_0000, 16),
    (0xac10_0000, 12),
    (0xc0a8_0000, 16),
    (0xe000_0000, 3),
];

static CLASSIFIER: [Insn; 5 + 5 * EXEMPT.len()] = {
    let mut program = [EXIT; 5 + 5 * EXEMPT.len()];
    // LD_ABS expects skb in r6 and returns the host-order destination in r0.
    program[0] = insn(MOV_REG, 0x16, 0, 0);
    program[1] = insn(LD_ABS_WORD, 0, 0, 16);
    program[2] = insn(MOV_REG, 0x07, 0, 0);
    let mut i = 0;
    while i < EXEMPT.len() {
        let (network, prefix) = EXEMPT[i];
        let start = 3 + i * 5;
        program[start] = insn(MOV_REG, 0x70, 0, 0);
        program[start + 1] = insn(AND32, 0, 0, u32::MAX << (32 - prefix));
        program[start + 2] = insn(JNE32, 0, 2, network);
        program[start + 3] = insn(MOV_IMM, 0, 0, 0);
        i += 1;
    }
    program[3 + i * 5] = insn(MOV_IMM, 0, 0, 1);
    program
};

const PIN: &[u8] = b"/sys/fs/bpf/arcadiaplus_";

fn pin_path(uid: i32) -> Option<[u8; PIN.len() + 11]> {
    if uid < 10_000 {
        return None;
    }
    let mut path = [0; PIN.len() + 11];
    path[..PIN.len()].copy_from_slice(PIN);
    let mut number = uid as u32;
    let mut end = PIN.len() + number.ilog10() as usize + 1;
    while number > 0 {
        end -= 1;
        path[end] = b'0' + (number % 10) as u8;
        number /= 10;
    }
    Some(path)
}

#[cfg(target_os = "android")]
mod android {
    use super::*;
    use core::ffi::{c_long, c_void};

    // Android NDK asm/unistd.h for the three ABIs packaged by Flutter.
    #[cfg(target_arch = "aarch64")]
    const SYS_BPF: c_long = 280;
    #[cfg(target_arch = "arm")]
    const SYS_BPF: c_long = 386;
    #[cfg(target_arch = "x86_64")]
    const SYS_BPF: c_long = 321;
    const BPF_PROG_LOAD: i32 = 5;
    const BPF_OBJ_PIN: i32 = 6;
    const BPF_PROG_TYPE_SOCKET_FILTER: u32 = 1;
    const ENOENT: i32 = 2;

    // Only the specified prefix of union bpf_attr is passed. The kernel
    // zero-extends it. Both pointers are __aligned_u64 even on ARMv7.
    #[repr(C, align(8))]
    struct Load {
        kind: u32,
        count: u32,
        instructions: u64,
        license: u64,
    }
    #[repr(C, align(8))]
    struct Pin {
        path: u64,
        fd: u32,
        flags: u32,
    }
    const _: () = assert!(size_of::<Load>() == 24 && size_of::<Pin>() == 16);

    #[link(name = "c")]
    unsafe extern "C" {
        fn geteuid() -> u32;
        fn syscall(number: c_long, ...) -> c_long;
        fn unlink(path: *const u8) -> i32;
        fn __errno() -> *mut i32;
        fn close(fd: i32) -> i32;
        fn umask(mask: u32) -> u32;
        fn abort() -> !;
    }

    #[cfg(not(test))]
    #[panic_handler]
    fn panic(_: &core::panic::PanicInfo<'_>) -> ! {
        // SAFETY: abort takes no arguments and terminates this loader only.
        unsafe { abort() }
    }

    #[unsafe(no_mangle)]
    pub extern "system" fn Java_com_blueokanna_arcadiaplus_ClassifierLoader_changePin(
        _env: *mut c_void,
        _class: *mut c_void,
        install: u8,
        uid: i32,
    ) -> i32 {
        let Some(path) = pin_path(uid) else { return 2 };
        // SAFETY: all pointers refer to initialized, live storage for the
        // duration of the synchronous calls. No JVM pointers are dereferenced.
        unsafe {
            if geteuid() != 0 || install > 1 {
                return 2;
            }
            if install == 0 {
                return i32::from(unlink(path.as_ptr()) != 0 && *__errno() != ENOENT);
            }
            let load = Load {
                kind: BPF_PROG_TYPE_SOCKET_FILTER,
                count: CLASSIFIER.len() as u32,
                instructions: CLASSIFIER.as_ptr() as u64,
                license: c"GPL".as_ptr() as u64,
            };
            let fd = syscall(SYS_BPF, BPF_PROG_LOAD, &raw const load, size_of::<Load>());
            if fd < 0 {
                return 1;
            }
            let pin = Pin {
                path: path.as_ptr() as u64,
                fd: fd as u32,
                flags: 0,
            };
            let mask = umask(0o077);
            let result = syscall(SYS_BPF, BPF_OBJ_PIN, &raw const pin, size_of::<Pin>());
            umask(mask);
            close(fd as i32);
            i32::from(result != 0)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_application_uids_produce_a_terminated_pin_path() {
        for uid in [-1, 0, 9999] {
            assert!(pin_path(uid).is_none());
        }
        for uid in [10000, 14725, 1010100, i32::MAX] {
            let path = pin_path(uid).unwrap();
            let name = core::ffi::CStr::from_bytes_until_nul(&path).unwrap();
            assert_eq!(
                name.to_str().unwrap(),
                format!("/sys/fs/bpf/arcadiaplus_{uid}")
            );
        }
    }

    #[test]
    fn ipv4_filter_preserves_all_exemption_boundaries() {
        assert_eq!(size_of::<Insn>(), 8);
        assert_eq!(CLASSIFIER[1].immediate, 16);
        let accepts = |ip: u32| {
            for rule in CLASSIFIER[3..].chunks_exact(5) {
                assert_eq!(rule[2].offset, 2);
                assert_eq!(rule[4].code, EXIT.code);
                if ip & rule[1].immediate == rule[2].immediate {
                    return rule[3].immediate != 0;
                }
            }
            CLASSIFIER[CLASSIFIER.len() - 2].immediate != 0
        };
        for (base, bits) in EXEMPT {
            let last = base | (u32::MAX >> bits);
            assert!(!accepts(base) && !accepts(last));
            assert!(base == 0 || accepts(base - 1));
            assert!(last == u32::MAX || accepts(last + 1));
        }
        assert!(!accepts(u32::from_be_bytes([100, 100, 100, 100])));
    }
}
