//! Standalone Windows bridge host for measuring working sets without Flutter or Python.
use std::ffi::{CStr, CString, c_char};
use std::io;

#[repr(C)]
struct Response {
    code: i32,
    data: *mut c_char,
}

#[link(name = "rust_lib_arcadiaplus", kind = "raw-dylib")]
unsafe extern "C" {
    fn corduit_call(method: *const c_char, arguments: *const c_char) -> Response;
    fn corduit_string_free(data: *mut c_char);
}

fn call(method: &CStr, arguments: &CStr) -> io::Result<()> {
    // The bridge borrows both strings for the call and owns the returned C string.
    let response = unsafe { corduit_call(method.as_ptr(), arguments.as_ptr()) };
    if response.data.is_null() {
        return Err(io::Error::other("Missing bridge response"));
    }
    let result = if response.code == 0 {
        Ok(())
    } else {
        let message = unsafe { CStr::from_ptr(response.data) };
        Err(io::Error::other(message.to_string_lossy().into_owned()))
    };
    unsafe { corduit_string_free(response.data) };
    result
}

fn main() -> io::Result<()> {
    let args = CString::new(std::fs::read("initialize.json")?)?;
    call(c"initialize_corduit", &args)?;
    drop(args);
    call(c"start_corduit", c"{}")?;
    // The controller owns the write end. EOF also cleans up after a controller exit.
    io::copy(&mut io::stdin(), &mut io::sink())?;
    call(c"stop_corduit", c"{}")
}
