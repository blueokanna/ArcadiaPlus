use std::ffi::c_void;
use std::ptr::{NonNull, null_mut};

use crate::canvas::Canvas;
use crate::ffi::guarded;
use crate::renderer::surface::Target;
use crate::session::Session;

#[unsafe(no_mangle)]
extern "C" fn arcadia_ios_canvas_open(app: *const Session, layer: *mut c_void) -> *mut Canvas {
    guarded(null_mut(), || {
        let Some((app, layer)) = (unsafe { app.as_ref() }).zip(NonNull::new(layer)) else {
            return null_mut();
        };
        // The UIView retains its CAMetalLayer until after close.
        Box::into_raw(Box::new(unsafe {
            Canvas::new(app.viewport.clone(), Target::Metal(layer))
        }))
    })
}

#[unsafe(no_mangle)]
extern "C" fn arcadia_ios_canvas_close(canvas: *mut Canvas) {
    guarded((), || {
        if !canvas.is_null() {
            unsafe {
                drop(Box::from_raw(canvas));
            }
        }
    });
}

#[unsafe(no_mangle)]
extern "C" fn arcadia_ios_canvas_suspend(canvas: *mut Canvas) {
    guarded((), || {
        if let Some(canvas) = unsafe { canvas.as_mut() } {
            canvas.suspend();
        }
    });
}

#[unsafe(no_mangle)]
extern "C" fn arcadia_ios_canvas_frame(
    canvas: *mut Canvas,
    width: u32,
    height: u32,
    scale: f32,
    left: f32,
    top: f32,
    right: f32,
    bottom: f32,
) -> i32 {
    guarded(-1, || {
        let Some(canvas) = (unsafe { canvas.as_mut() }) else {
            return -1;
        };
        match canvas.frame([width, height], scale, [left, top, right, bottom]) {
            Ok(status) => status,
            Err(error) => {
                log::error!("{error}");
                -1
            }
        }
    })
}
