use std::fs::File;
use std::os::fd::{FromRawFd, OwnedFd};

use crate::engine::Source;

pub fn import_source(fd: i32, name: String) -> Option<Source> {
    if fd < 0 {
        return None;
    }
    // Every host transfers a descriptor that it detached or duplicated for this call.
    Some(Source::File(
        File::from(unsafe { OwnedFd::from_raw_fd(fd) }),
        name,
    ))
}

pub fn guarded<T>(failure: T, f: impl FnOnce() -> T) -> T {
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)) {
        Ok(value) => value,
        Err(_) => {
            log::error!("A native application callback panicked");
            failure
        }
    }
}

#[cfg(any(target_os = "ios", target_env = "ohos"))]
mod c_api {
    use std::ffi::{CStr, CString, c_char};
    use std::path::PathBuf;
    use std::ptr::null_mut;
    use std::sync::Arc;

    use super::{guarded, import_source};
    use crate::session::Session;

    pub unsafe fn string<'a>(ptr: *const c_char) -> Option<&'a str> {
        if ptr.is_null() {
            return None;
        }
        unsafe { CStr::from_ptr(ptr) }.to_str().ok()
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_open(
        path: *const c_char,
        key: u64,
        wake: extern "C" fn(u64),
    ) -> *mut Session {
        guarded(null_mut(), || {
            let Some(path) = (unsafe { string(path) }) else {
                return null_mut();
            };
            match Session::new(PathBuf::from(path), Arc::new(move || wake(key))) {
                Ok(app) => Box::into_raw(Box::new(app)),
                Err(error) => {
                    log::error!("Open ArcadiaPro: {error}");
                    null_mut()
                }
            }
        })
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_close(app: *mut Session) {
        guarded((), || {
            if !app.is_null() {
                unsafe {
                    drop(Box::from_raw(app));
                }
            }
        });
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_poll(app: *mut Session) -> i32 {
        guarded(-1, || unsafe { app.as_mut() }.map_or(-1, Session::poll))
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_dark(app: *const Session) -> bool {
        guarded(false, || unsafe { app.as_ref() }.is_some_and(Session::dark))
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_back(app: *mut Session) -> bool {
        guarded(false, || unsafe { app.as_mut() }.is_some_and(Session::back))
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_input(app: *mut Session, kind: i32, x: f32, y: f32) -> i32 {
        guarded(0, || {
            unsafe { app.as_mut() }.map_or(0, |app| app.input(kind, x, y) as i32)
        })
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_semantics(app: *const Session) -> *mut c_char {
        guarded(null_mut(), || {
            unsafe { app.as_ref() }
                .and_then(|app| app.viewport.semantics_since(0))
                .and_then(|semantics| nextjson::to_vec(&semantics).ok())
                .and_then(|bytes| CString::new(bytes).ok())
                .map_or(null_mut(), CString::into_raw)
        })
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_string_free(text: *mut c_char) {
        if !text.is_null() {
            unsafe {
                drop(CString::from_raw(text));
            }
        }
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_action(app: *mut Session, token: *const c_char) -> i32 {
        guarded(0, || {
            let Some((app, token)) = (unsafe { app.as_mut().zip(string(token)) }) else {
                return 0;
            };
            app.accessible_action(token) as i32
        })
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_take_clipboard(app: *mut Session) -> *mut c_char {
        guarded(null_mut(), || {
            unsafe { app.as_mut() }
                .and_then(Session::take_clipboard)
                .and_then(|text| CString::new(text).ok())
                .map_or(null_mut(), CString::into_raw)
        })
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_import_subscription(app: *mut Session, url: *const c_char) {
        guarded((), || {
            if let Some(app) = unsafe { app.as_mut() } {
                app.import_subscription(unsafe { string(url) }.map(str::to_owned));
            }
        });
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_import_clipboard(app: *mut Session, text: *const c_char) {
        guarded((), || {
            if let Some(app) = unsafe { app.as_mut() } {
                app.import_clipboard(unsafe { string(text) }.map(str::to_owned));
            }
        });
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_scan_qr(app: *mut Session, text: *const c_char) {
        guarded((), || {
            if let Some(app) = unsafe { app.as_mut() } {
                app.scan_qr(unsafe { string(text) }.map(str::to_owned));
            }
        });
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_environment(
        app: *mut Session,
        dark: bool,
        reduced: bool,
        locale: *const c_char,
    ) {
        guarded((), || {
            if let Some(app) = unsafe { app.as_mut() } {
                app.environment(dark, reduced, unsafe { string(locale) }.unwrap_or_default());
            }
        });
    }

    #[unsafe(no_mangle)]
    extern "C" fn arcadia_app_import(app: *mut Session, fd: i32, name: *const c_char) {
        guarded((), || {
            let source = import_source(fd, unsafe { string(name) }.unwrap_or_default().into());
            if let Some(app) = unsafe { app.as_mut() } {
                app.import(source);
            }
        });
    }
}
