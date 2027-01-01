use std::ffi::{c_char, c_void};
use std::ptr::{NonNull, null_mut};
use std::sync::{
    Arc, Mutex, Weak,
    atomic::{AtomicUsize, Ordering},
};
use std::thread::{self, JoinHandle, Thread};

use crate::canvas::{Canvas, FRAME_AGAIN, FRAME_SEMANTICS};
use crate::ffi::guarded;
use crate::renderer::surface::Target;
use crate::screen::viewport::Viewport;
use crate::session::Session;

#[link(name = "native_vsync")]
unsafe extern "C" {
    fn OH_NativeVSync_Create(name: *const c_char, length: u32) -> *mut c_void;
    fn OH_NativeVSync_Destroy(clock: *mut c_void);
    fn OH_NativeVSync_RequestFrame(
        clock: *mut c_void,
        callback: extern "C" fn(i64, *mut c_void),
        data: *mut c_void,
    ) -> i32;
}

#[derive(Default)]
struct Signals {
    stop: bool,
    visible: bool,
    dirty: bool,
    ready: bool,
    dimensions: [u32; 2],
    scale: f32,
    refresh: f32,
}

struct Worker {
    signals: Arc<Mutex<Signals>>,
    thread: JoinHandle<()>,
}

struct Callback {
    generation: usize,
    signals: Weak<Mutex<Signals>>,
    wake: Thread,
}

static CALLBACK: Mutex<Option<Callback>> = Mutex::new(None);
static GENERATION: AtomicUsize = AtomicUsize::new(1);

extern "C" fn vsync(_: i64, identity: *mut c_void) {
    let callback = CALLBACK.lock().unwrap_or_else(|error| error.into_inner());
    if let Some(callback) = callback
        .as_ref()
        .filter(|entry| entry.generation == identity as usize)
        && let Some(signals) = callback.signals.upgrade()
    {
        signals
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .ready = true;
        callback.wake.unpark();
    }
}

#[repr(C)]
struct RateRange {
    min: i32,
    max: i32,
    expected: i32,
}

struct Clock {
    clock: NonNull<c_void>,
    generation: usize,
    set_rate: Option<unsafe extern "C" fn(*mut c_void, *mut RateRange) -> i32>,
}

impl Clock {
    fn open(signals: &Arc<Mutex<Signals>>) -> Option<Self> {
        let clock = NonNull::new(unsafe { OH_NativeVSync_Create(c"ArcadiaPro".as_ptr(), 10) })?;
        let generation = GENERATION.fetch_add(1, Ordering::Relaxed);
        *CALLBACK.lock().unwrap_or_else(|error| error.into_inner()) = Some(Callback {
            generation,
            signals: Arc::downgrade(signals),
            wake: thread::current(),
        });
        let address = unsafe {
            libc::dlsym(
                libc::RTLD_DEFAULT,
                c"OH_NativeVSync_SetExpectedFrameRateRange".as_ptr(),
            )
        };
        let set_rate = NonNull::new(address).map(|address| unsafe {
            std::mem::transmute::<
                *mut c_void,
                unsafe extern "C" fn(*mut c_void, *mut RateRange) -> i32,
            >(address.as_ptr())
        });
        Some(Self {
            clock,
            generation,
            set_rate,
        })
    }

    fn hint(&self, rate: f32) {
        if let Some(set_rate) = self.set_rate
            && (24.0..=480.0).contains(&rate)
        {
            let preferred = rate.round() as i32;
            let mut range = RateRange {
                min: 24,
                max: preferred,
                expected: preferred,
            };
            unsafe {
                set_rate(self.clock.as_ptr(), &mut range);
            }
        }
    }

    fn request(&self) -> Result<(), String> {
        // The callback receives a generation number. It never dereferences the token.
        let status = unsafe {
            OH_NativeVSync_RequestFrame(self.clock.as_ptr(), vsync, self.generation as *mut c_void)
        };
        if status == 0 {
            Ok(())
        } else {
            Err(format!("Request HarmonyOS vsync: {status}"))
        }
    }
}

impl Drop for Clock {
    fn drop(&mut self) {
        {
            let mut callback = CALLBACK.lock().unwrap_or_else(|error| error.into_inner());
            if callback
                .as_ref()
                .is_some_and(|entry| entry.generation == self.generation)
            {
                *callback = None;
            }
        }
        unsafe { OH_NativeVSync_Destroy(self.clock.as_ptr()) };
    }
}

fn render(
    address: usize,
    viewport: Arc<Viewport>,
    signals: Arc<Mutex<Signals>>,
    publish_semantics: impl Fn(),
) -> Result<(), String> {
    let window =
        NonNull::new(address as *mut c_void).ok_or("The XComponent window is unavailable")?;
    let clock = Clock::open(&signals).ok_or("Could not open OH_NativeVSync")?;
    let mut canvas = unsafe { Canvas::new(viewport, Target::Harmony(window)) };
    let mut waiting = false;
    let mut wants_frame = true;
    let mut hinted = 0.0;
    loop {
        let (active, dimensions, scale, refresh, dirty, ready) = {
            let mut state = signals.lock().unwrap_or_else(|error| error.into_inner());
            if state.stop {
                break;
            }
            (
                state.visible && !state.dimensions.contains(&0),
                state.dimensions,
                state.scale,
                state.refresh,
                std::mem::take(&mut state.dirty),
                std::mem::take(&mut state.ready),
            )
        };
        if ready {
            waiting = false;
        }
        if active {
            if hinted != refresh {
                clock.hint(refresh);
                hinted = refresh;
            }
            wants_frame |= dirty;
            if ready && wants_frame {
                let status = canvas.frame(dimensions, scale, [0.0; 4])?;
                wants_frame = status & FRAME_AGAIN != 0;
                if status & FRAME_SEMANTICS != 0 {
                    publish_semantics();
                }
            }
            if wants_frame && !waiting {
                clock.request()?;
                waiting = true;
            }
        } else {
            wants_frame = true;
        }
        thread::park();
    }
    Ok(())
}

#[unsafe(no_mangle)]
extern "C" fn arcadia_harmony_open(
    window: *mut c_void,
    app: *const Session,
    key: u64,
    notify: extern "C" fn(u64, u32),
) -> *mut Worker {
    guarded(null_mut(), || {
        let Some(app) = (unsafe { app.as_ref() }) else {
            return null_mut();
        };
        if window.is_null() {
            return null_mut();
        }
        let address = window as usize;
        let viewport = app.viewport.clone();
        let signals = Arc::new(Mutex::new(Signals::default()));
        let worker_signals = signals.clone();
        let thread = thread::Builder::new()
            .name("arcadiapro-vulkan".into())
            .spawn(move || {
                guarded((), || {
                    if let Err(message) =
                        render(address, viewport, worker_signals, || notify(key, 2))
                    {
                        log::error!("{message}");
                        notify(key, 1);
                    }
                });
            });
        thread.map_or(null_mut(), |thread| {
            Box::into_raw(Box::new(Worker { signals, thread }))
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn arcadia_harmony_close(worker: *mut Worker) {
    guarded((), || {
        if worker.is_null() {
            return;
        }
        let worker = unsafe { Box::from_raw(worker) };
        worker
            .signals
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .stop = true;
        worker.thread.thread().unpark();
        let _ = worker.thread.join();
    });
}

#[unsafe(no_mangle)]
extern "C" fn arcadia_harmony_update(
    worker: *mut Worker,
    width: u32,
    height: u32,
    scale: f32,
    refresh: f32,
    visible: bool,
) {
    guarded((), || {
        if let Some(worker) = unsafe { worker.as_ref() } {
            let mut state = worker
                .signals
                .lock()
                .unwrap_or_else(|error| error.into_inner());
            state.dimensions = [width, height];
            state.scale = scale;
            state.refresh = refresh;
            state.visible = visible;
            state.dirty = true;
            worker.thread.thread().unpark();
        }
    });
}
