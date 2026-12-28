#![no_std]

use core::arch::wasm32::unreachable;
use core::cell::UnsafeCell;
use core::ffi::{CStr, c_char, c_void};
use core::{ptr, slice};

// The bindings and inline value operations come from the same pinned crate
// as the QuickJS C library. On wasm32 its JSValue is a NaN-boxed u64.
#[allow(
    dead_code,
    non_camel_case_types,
    non_snake_case,
    non_upper_case_globals,
    unused_imports
)]
#[allow(unsafe_op_in_unsafe_fn)]
mod quickjs {
    use core::ptr;

    include!(concat!(
        env!("QUICKJS_BINDINGS_SRC"),
        "/bindings/wasm32-wasip1.rs"
    ));
    include!(concat!(
        env!("QUICKJS_BINDINGS_SRC"),
        "/inlines/ptr_32_nan_boxing.rs"
    ));
    include!(concat!(env!("QUICKJS_BINDINGS_SRC"), "/inlines/common.rs"));
}
use quickjs::*;

const MAX_DOCUMENT: usize = 16 << 20;
const MAX_SCRIPT: usize = 1 << 20;
const ERRNO_BADF: u16 = 8;
const ERRNO_IO: u16 = 29;

struct Snapshot {
    entropy: [u8; 96],
    cursor: usize,
    time_ns: u64,
}

struct Invocation(UnsafeCell<Snapshot>);

// A Corduit store invokes the transform once. This wasm32 module has no
// shared memory or host callbacks, so these libc shims cannot race or reenter.
unsafe impl Sync for Invocation {}

static INVOCATION: Invocation = Invocation(UnsafeCell::new(Snapshot {
    entropy: [0; 96],
    cursor: 0,
    time_ns: 0,
}));

#[panic_handler]
fn panic(_: &core::panic::PanicInfo<'_>) -> ! {
    unreachable()
}

fn nibble(byte: u8) -> u8 {
    match byte {
        b'0'..=b'9' => byte - b'0',
        b'a'..=b'f' => byte - b'a' + 10,
        _ => unreachable(),
    }
}

fn read_snapshot(input: &[u8]) -> Snapshot {
    let Some((time, rest)) = input
        .strip_prefix(b"{\"args\":[\"")
        .and_then(|s| s.split_at_checked(16))
    else {
        unreachable();
    };
    let Some((entropy, rest)) = rest.split_at_checked(192) else {
        unreachable();
    };
    if !rest.starts_with(b"\"") {
        unreachable();
    }
    let mut seed = [0; 96];
    for (slot, &[high, low]) in seed.iter_mut().zip(entropy.as_chunks::<2>().0) {
        *slot = nibble(high) << 4 | nibble(low);
    }
    Snapshot {
        entropy: seed,
        cursor: 0,
        time_ns: time
            .iter()
            .fold(0, |ns, &byte| (ns << 4) | u64::from(nibble(byte))),
    }
}

// The only effects implemented for the pinned wasi-libc are supplied by the
// request. No operation crosses into the host, including diagnostic writes.
#[unsafe(no_mangle)]
unsafe extern "C" fn __wrap___wasi_random_get(dest: *mut u8, len: usize) -> u16 {
    // SAFETY: wasi-libc supplies a writable output buffer of `len` bytes.
    unsafe {
        let state = &mut *INVOCATION.0.get();
        let remaining = &state.entropy[state.cursor..];
        let Some(bytes) = remaining.get(..len) else {
            return ERRNO_IO;
        };
        if len != 0 {
            ptr::copy_nonoverlapping(bytes.as_ptr(), dest, len);
            state.cursor += len;
        }
    }
    0
}

#[unsafe(no_mangle)]
unsafe extern "C" fn __wrap___wasi_clock_time_get(_: u32, _: u64, time: *mut u64) -> u16 {
    // SAFETY: wasi-libc supplies a writable timestamp output.
    unsafe { time.write((*INVOCATION.0.get()).time_ns) };
    0
}

#[unsafe(no_mangle)]
extern "C" fn __wrap___wasi_fd_close(_: i32) -> u16 {
    ERRNO_BADF
}

#[unsafe(no_mangle)]
extern "C" fn __wrap___wasi_fd_fdstat_get(_: i32, _: *mut c_void) -> u16 {
    ERRNO_BADF
}

#[unsafe(no_mangle)]
extern "C" fn __wrap___wasi_fd_seek(_: i32, _: i64, _: u8, _: *mut u64) -> u16 {
    ERRNO_BADF
}

#[unsafe(no_mangle)]
extern "C" fn __wrap___wasi_fd_write(_: i32, _: *const c_void, _: usize, _: *mut usize) -> u16 {
    ERRNO_BADF
}

unsafe extern "C" {
    fn malloc(len: usize) -> *mut u8;
}

#[unsafe(no_mangle)]
extern "C" fn alloc(len: usize) -> *mut u8 {
    if len > MAX_DOCUMENT {
        unreachable();
    }
    // SAFETY: malloc owns this allocation for the lifetime of the store.
    unsafe {
        let input = malloc(len + 1);
        if input.is_null() {
            unreachable();
        }
        input.add(len).write(0);
        input
    }
}

fn checked(value: JSValue) -> JSValue {
    // SAFETY: reading the tag does not access the value's pointer payload.
    if unsafe { JS_IsException(value) } {
        unreachable();
    }
    value
}

struct Context(*mut JSContext);

impl Context {
    fn eval(&self, code: &CStr, filename: &CStr, flags: u32) -> JSValue {
        // SAFETY: the C strings remain alive and NUL-terminated during parsing.
        unsafe {
            JS_Eval(
                self.0,
                code.as_ptr(),
                code.count_bytes() as size_t,
                filename.as_ptr(),
                flags as i32,
            )
        }
    }

    fn settle(&self, value: JSValue) -> JSValue {
        // SAFETY: all values and the pending jobs belong to this live runtime.
        unsafe {
            let value = checked(value);
            if !JS_IsPromise(value) {
                return value;
            }
            while JS_PromiseState(self.0, value) == JSPromiseStateEnum_JS_PROMISE_PENDING {
                let mut job = ptr::null_mut();
                if JS_ExecutePendingJob(JS_GetRuntime(self.0), &mut job) <= 0 {
                    unreachable();
                }
            }
            if JS_PromiseState(self.0, value) != JSPromiseStateEnum_JS_PROMISE_FULFILLED {
                unreachable();
            }
            checked(JS_PromiseResult(self.0, value))
        }
    }

    fn install_console(&self) {
        extern "C" fn discard(_: *mut JSContext, _: JSValue, _: i32, _: *mut JSValue) -> JSValue {
            JS_UNDEFINED
        }
        // SAFETY: QuickJS retains consumed values as properties. No callback
        // reads or stringifies JavaScript arguments.
        unsafe {
            let console = checked(JS_NewObject(self.0));
            for name in [
                c"log", c"info", c"debug", c"warn", c"error", c"trace", c"table", c"dir",
                c"assert", c"time", c"timeEnd",
            ] {
                let method = checked(JS_NewCFunction2(
                    self.0,
                    Some(discard),
                    name.as_ptr(),
                    0,
                    JSCFunctionEnum_JS_CFUNC_generic,
                    0,
                ));
                if JS_SetPropertyStr(self.0, console, name.as_ptr(), method) < 0 {
                    unreachable();
                }
            }
            let global = checked(JS_GetGlobalObject(self.0));
            if JS_SetPropertyStr(self.0, global, c"console".as_ptr(), console) < 0 {
                unreachable();
            }
            JS_FreeValue(self.0, global);
        }
    }

    fn entry(&self, code: *const c_char, len: size_t) -> JSValue {
        let ctx = self.0;
        // SAFETY: `code` points to the string allocated by QuickJS in `ctx`.
        // Its explicit length preserves embedded NULs for the parser.
        unsafe {
            let file = c"policy.js".as_ptr();
            let script = JS_Eval(
                ctx,
                code,
                len,
                file,
                (JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_COMPILE_ONLY) as i32,
            );
            if !JS_IsException(script) {
                checked(JS_EvalFunction(ctx, script));
                return checked(self.eval(c"main", c"entry", JS_EVAL_TYPE_GLOBAL));
            }
            // Only retry parsing. Once any top-level code runs, failures trap.
            JS_FreeValue(ctx, JS_GetException(ctx));
            let module = checked(JS_Eval(
                ctx,
                code,
                len,
                file,
                (JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY) as i32,
            ));
            if JS_VALUE_GET_TAG(module) != JS_TAG_MODULE {
                unreachable();
            }
            self.settle(JS_EvalFunction(ctx, JS_DupValue(ctx, module)));
            let exports = checked(JS_GetModuleNamespace(ctx, JS_VALUE_GET_PTR(module).cast()));
            let main = checked(JS_GetPropertyStr(ctx, exports, c"main".as_ptr()));
            if JS_IsUndefined(main) {
                checked(JS_GetPropertyStr(ctx, exports, c"default".as_ptr()))
            } else {
                main
            }
        }
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn transform(input: *const u8, len: usize) -> u64 {
    if input.is_null() || len > MAX_DOCUMENT {
        unreachable();
    }
    // SAFETY: the host copies `len` bytes into the buffer returned by `alloc`,
    // which reserves its trailing NUL. QuickJS objects and the returned string
    // remain live until the host copies the result and drops the entire store.
    unsafe {
        INVOCATION
            .0
            .get()
            .write(read_snapshot(slice::from_raw_parts(input, len)));
        let runtime = JS_NewRuntime();
        if runtime.is_null() {
            unreachable();
        }
        JS_SetMaxStackSize(runtime, 768 * 1024);
        let ctx = JS_NewContext(runtime);
        if ctx.is_null() {
            unreachable();
        }
        let request = checked(JS_ParseJSON(
            ctx,
            input.cast(),
            len as size_t,
            c"input".as_ptr(),
        ));
        let args = checked(JS_GetPropertyStr(ctx, request, c"args".as_ptr()));
        let source = checked(JS_GetPropertyUint32(ctx, args, 1));
        let mut config = checked(JS_GetPropertyUint32(ctx, args, 2));
        if !JS_IsString(source) || !JS_IsObject(config) {
            unreachable();
        }
        let mut len = 0;
        let code = JS_ToCStringLen(ctx, &mut len, source);
        if code.is_null() || len as usize > MAX_SCRIPT {
            unreachable();
        }
        let context = Context(ctx);
        context.install_console();
        let entry = context.entry(code, len as size_t);
        if !JS_IsFunction(ctx, entry) {
            unreachable();
        }
        let result = context.settle(JS_Call(ctx, entry, JS_UNDEFINED, 1, &mut config));
        if !JS_IsObject(result) || JS_IsArray(result) {
            unreachable();
        }
        let json = checked(JS_JSONStringify(ctx, result, JS_UNDEFINED, JS_UNDEFINED));
        if !JS_IsString(json) {
            unreachable();
        }
        let output = JS_ToCStringLen(ctx, &mut len, json);
        if output.is_null() || len as usize > MAX_DOCUMENT {
            unreachable();
        }
        ((output as usize as u64) << 32) | len as u64
    }
}
