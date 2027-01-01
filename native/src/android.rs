use std::ffi::c_void;
use std::path::PathBuf;
use std::ptr::{NonNull, null_mut};
use std::sync::Arc;

use jni::objects::{JObject, JString};
use jni::sys::{jlong, jobject, jstring};
use jni::{EnvUnowned, Outcome};

use crate::canvas::Canvas;
use crate::ffi::{guarded, import_source};
use crate::renderer::surface::Target;
use crate::session::Session;

#[link(name = "android")]
unsafe extern "C" {
    fn ANativeWindow_fromSurface(env: *mut jni::sys::JNIEnv, surface: jobject) -> *mut c_void;
    fn ANativeWindow_release(window: *mut c_void);
}

struct NativeWindow(NonNull<c_void>);

impl Drop for NativeWindow {
    fn drop(&mut self) {
        unsafe {
            ANativeWindow_release(self.0.as_ptr());
        }
    }
}

struct AndroidCanvas {
    canvas: Canvas,
    _window: NativeWindow,
}

#[unsafe(no_mangle)]
extern "system" fn Java_com_blueokanna_arcadiapro_HostActivity_nativeOpen(
    mut env: EnvUnowned<'_>,
    owner: JObject<'_>,
    path: JString<'_>,
) -> jlong {
    guarded(0, || {
        android_logger::init_once(
            android_logger::Config::default()
                .with_tag("ArcadiaPro")
                .with_max_level(log::LevelFilter::Info),
        );
        let result = env
            .with_env(|env| {
                let path = path.try_to_string(env)?;
                let activity = env.new_global_ref(&owner)?;
                let vm = env.get_java_vm()?;
                let wake = Arc::new(move || {
                    let _ = vm.attach_current_thread(|env| {
                        env.call_method(
                            &activity,
                            jni::jni_str!("requestPoll"),
                            jni::jni_sig!("()V"),
                            &[],
                        )?;
                        Ok::<_, jni::errors::Error>(())
                    });
                });
                Ok::<_, jni::errors::Error>(Session::new(PathBuf::from(path), wake))
            })
            .into_outcome();
        if let Outcome::Ok(Ok(app)) = result {
            Box::into_raw(Box::new(app)) as jlong
        } else {
            0
        }
    })
}

#[unsafe(no_mangle)]
extern "system" fn Java_com_blueokanna_arcadiapro_HostActivity_nativeClose(
    _: EnvUnowned<'_>,
    _: JObject<'_>,
    app: jlong,
) {
    guarded((), || {
        if app != 0 {
            unsafe {
                drop(Box::from_raw(app as *mut Session));
            }
        }
    });
}

#[unsafe(no_mangle)]
extern "system" fn Java_com_blueokanna_arcadiapro_HostActivity_nativePoll(
    _: EnvUnowned<'_>,
    _: JObject<'_>,
    app: jlong,
) -> i32 {
    guarded(-1, || unsafe { (app as *mut Session).as_mut() }.map_or(-1, Session::poll))
}

#[unsafe(no_mangle)]
extern "system" fn Java_com_blueokanna_arcadiapro_HostActivity_nativeDark(
    _: EnvUnowned<'_>, _: JObject<'_>, app: jlong,
) -> bool {
    guarded(false, || unsafe { (app as *const Session).as_ref() }.is_some_and(Session::dark))
}

#[unsafe(no_mangle)]
extern "system" fn Java_com_blueokanna_arcadiapro_HostActivity_nativeBack(
    _: EnvUnowned<'_>, _: JObject<'_>, app: jlong,
) -> bool {
    guarded(false, || unsafe { (app as *mut Session).as_mut() }.is_some_and(Session::back))
}

#[unsafe(no_mangle)]
extern "system" fn Java_com_blueokanna_arcadiapro_HostActivity_nativeInput(
    _: EnvUnowned<'_>, _: JObject<'_>, app: jlong, kind: i32, x: f32, y: f32,
) -> bool {
    guarded(false, || unsafe { (app as *mut Session).as_mut() }.is_some_and(|app| app.input(kind, x, y)))
}

#[unsafe(no_mangle)]
extern "system" fn Java_com_blueokanna_arcadiapro_HostActivity_nativeSemantics(
    mut env: EnvUnowned<'_>, _: JObject<'_>, app: jlong,
) -> jstring {
    guarded(null_mut(), || {
        let Some(tree) = (unsafe { (app as *const Session).as_ref() }).and_then(|app| app.viewport.semantics()) else {
            return null_mut();
        };
        let Ok(update) = serde_json::to_string(&tree) else {
            return null_mut();
        };
        match env
            .with_env(|env| env.new_string(&update).map(JString::into_raw))
            .into_outcome()
        {
            Outcome::Ok(value) => value,
            _ => null_mut(),
        }
    })
}

#[unsafe(no_mangle)]
extern "system" fn Java_com_blueokanna_arcadiapro_HostActivity_nativeAction(
    mut env: EnvUnowned<'_>,
    _: JObject<'_>,
    app: jlong,
    token: JString<'_>,
) -> bool {
    guarded(false, || {
        let Some(app) = (unsafe { (app as *mut Session).as_mut() }) else {
            return false;
        };
        match env.with_env(|env| token.try_to_string(env)).into_outcome() {
            Outcome::Ok(token) => app.accessible_action(&token),
            _ => false,
        }
    })
}

#[unsafe(no_mangle)]
extern "system" fn Java_com_blueokanna_arcadiapro_HostActivity_nativeEnvironment(
    mut env: EnvUnowned<'_>,
    _: JObject<'_>,
    app: jlong,
    dark: bool,
    reduced: bool,
    locale: JString<'_>,
) {
    guarded((), || {
        let Some(app) = (unsafe { (app as *mut Session).as_mut() }) else {
            return;
        };
        if let Outcome::Ok(locale) = env.with_env(|env| locale.try_to_string(env)).into_outcome() {
            app.environment(dark, reduced, &locale);
        }
    });
}

#[unsafe(no_mangle)]
extern "system" fn Java_com_blueokanna_arcadiapro_HostActivity_nativeImport(
    mut env: EnvUnowned<'_>,
    _: JObject<'_>,
    app: jlong,
    fd: i32,
    name: JString<'_>,
) {
    guarded((), || {
        let name = match env.with_env(|env| name.try_to_string(env)).into_outcome() {
            Outcome::Ok(name) => name,
            _ => String::new(),
        };
        let source = import_source(fd, name);
        if let Some(app) = unsafe { (app as *mut Session).as_mut() } {
            app.import(source);
        }
    });
}

#[unsafe(no_mangle)]
extern "system" fn Java_com_blueokanna_arcadiapro_HostActivity_nativeOpenCanvas(
    mut env: EnvUnowned<'_>,
    _: JObject<'_>,
    app: jlong,
    surface: JObject<'_>,
) -> jlong {
    guarded(0, || {
        let Some(app) = (unsafe { (app as *const Session).as_ref() }) else {
            return 0;
        };
        let created = env
            .with_env(|env| {
                Ok::<_, jni::errors::Error>(
                    NonNull::new(unsafe {
                        ANativeWindow_fromSurface(env.get_raw(), surface.as_raw())
                    })
                    .map(NativeWindow),
                )
            })
            .into_outcome();
        let Outcome::Ok(Some(window)) = created else {
            return 0;
        };
        let canvas = unsafe { Canvas::new(app.viewport.clone(), Target::Android(window.0)) };
        Box::into_raw(Box::new(AndroidCanvas {
            canvas,
            _window: window,
        })) as jlong
    })
}

#[unsafe(no_mangle)]
extern "system" fn Java_com_blueokanna_arcadiapro_HostActivity_nativeCloseCanvas(
    _: EnvUnowned<'_>,
    _: JObject<'_>,
    canvas: jlong,
) {
    guarded((), || {
        if canvas != 0 {
            unsafe {
                drop(Box::from_raw(canvas as *mut AndroidCanvas));
            }
        }
    });
}

#[unsafe(no_mangle)]
extern "system" fn Java_com_blueokanna_arcadiapro_HostActivity_nativeFrame(
    _: EnvUnowned<'_>,
    _: JObject<'_>,
    canvas: jlong,
    width: i32,
    height: i32,
    scale: f32,
    left: f32,
    top: f32,
    right: f32,
    bottom: f32,
) -> i32 {
    guarded(-1, || {
        let Some(canvas) = (unsafe { (canvas as *mut AndroidCanvas).as_mut() }) else {
            return -1;
        };
        match canvas
            .canvas
            .frame([width.max(0) as u32, height.max(0) as u32], scale, [left, top, right, bottom])
        {
            Ok(status) => status,
            Err(error) => {
                log::error!("{error}");
                -1
            }
        }
    })
}
