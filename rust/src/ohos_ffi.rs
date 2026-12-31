//! Native entry points for the HarmonyOS VPN extension process.
//!
//! The VPN data path runs where the tunnel fd is born: inside the
//! `VpnExtensionAbility` process. That process hosts no Flutter engine, so the
//! Calivene surface is not available to it — these `extern "C"` functions are the
//! whole interface, wrapped by the small NAPI module under
//! `ohos/entry/src/main/cpp` that the ArkTS side imports as
//! `libarcadia_core.so`.
//!
//! The extension owns three things, and so does this module:
//!
//! * the engine itself — the same `initialize_corduit`/`start_corduit` pair the
//!   app's own process uses, fed the config the UI process wrote to the shared
//!   sandbox;
//! * the tun fd `vpnConnection.create(...)` returned;
//! * the tunnel exemption for the engine's own dials, through one of two
//!   mechanisms the ArkTS side picks between: `protectProcessNet` (API 22+),
//!   recorded here as a boolean, or the per-fd `protect` callback registered
//!   through [`arcadia_ohos_set_protect_callback`] on older devices.
//!
//! # Failure policy
//!
//! Commands return `0` on success and negative codes on failure. The health
//! check returns `1` only while both workers are running. Catch unwinding
//! panics before they can cross the C ABI.

use std::ffi::{CStr, c_char, c_int};
use std::panic::{AssertUnwindSafe, catch_unwind};

use tracing::{error, info, warn};

/// Run `body`, converting a panic into the generic failure code.
fn guarded(body: impl FnOnce() -> c_int) -> c_int {
    match catch_unwind(AssertUnwindSafe(body)) {
        Ok(code) => code,
        Err(_) => {
            error!("panic escaped a HarmonyOS entry point; returning failure");
            -1
        }
    }
}

/// Refresh the VPN extension's physical resolvers on a native worker.
///
/// # Safety
/// `addresses` must remain a valid NUL-terminated string throughout the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn arcadia_ohos_network_changed(addresses: *const c_char) -> c_int {
    guarded(|| {
        // SAFETY: NAPI keeps the argument alive until the worker returns.
        let addresses = unsafe { read_cstr(addresses) }.unwrap_or_default();
        crate::engine_profile::physical_network_changed(&addresses)
    })
}

/// Read a NUL-terminated string, `None` when the pointer is null or not UTF-8.
unsafe fn read_cstr(pointer: *const c_char) -> Option<String> {
    if pointer.is_null() {
        return None;
    }
    // Safety: the NAPI wrapper hands over pointers into strings that live for
    // the duration of the call and are NUL-terminated by construction.
    let value = unsafe { CStr::from_ptr(pointer) };
    value.to_str().ok().map(str::to_owned)
}

/// Install a file-backed subscriber for the extension process, once.
///
/// The extension has no log panel and no console; the file inside the app
/// sandbox is the only place its engine can be debugged from, and the UI
/// process can read the same file because both run under the app's sandbox.
fn init_logging(path: &str) {
    static ONCE: std::sync::Once = std::sync::Once::new();
    ONCE.call_once(|| {
        let path = std::path::PathBuf::from(path);
        let make_writer = move || -> Box<dyn std::io::Write + Send> {
            match std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(&path)
            {
                Ok(file) => Box::new(file),
                Err(_) => Box::new(std::io::sink()),
            }
        };
        let _ = tracing_subscriber::fmt()
            .with_ansi(false)
            .with_writer(make_writer)
            .with_env_filter(tracing_subscriber::EnvFilter::new("info"))
            .try_init();
    });
}

/// Start the engine and the packet path for one VPN session.
///
/// Returns `0` when the tunnel is up; negative codes name the stage that
/// failed (`-2` arguments, `-3` config unreadable, `-4` engine init, `-5`
/// engine start, `-6` packet path, `-7` protection, `-8` mode, `-9` selectors).
///
/// # Safety
///
/// All string pointers must be NUL-terminated UTF-8 or null;
/// `tun_fd` must be a valid descriptor owned by the calling process.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn arcadia_ohos_start(
    config_path: *const c_char,
    geoip_path: *const c_char,
    log_path: *const c_char,
    tun_fd: c_int,
    protect_process: c_int,
    mode: *const c_char,
) -> c_int {
    guarded(|| {
        if tun_fd < 0 {
            error!("arcadia_ohos_start: negative tun descriptor {tun_fd}");
            return -2;
        }
        let Some(config_path) = (unsafe { read_cstr(config_path) }) else {
            error!("arcadia_ohos_start: no config path");
            return -2;
        };
        if let Some(log_path) = unsafe { read_cstr(log_path) } {
            init_logging(&log_path);
        }

        let config = match std::fs::read_to_string(&config_path) {
            Ok(config) => config,
            Err(error) => {
                error!("the engine config at {config_path} is unreadable: {error}");
                return -3;
            }
        };

        if let Err(error) = crate::engine_profile::check_outbound_wire(&config) {
            error!("engine profile rejected: {error}");
            return -4;
        }
        match unsafe { read_cstr(geoip_path) } {
            Some(path) => match crate::geo_database::install(std::path::Path::new(&path)) {
                Ok(kind) => info!("Geo database registered as {}: {path}", kind.as_str()),
                Err(error) => warn!("Geo database unusable, GEO rules stay inert: {error}"),
            },
            None => warn!("no Geo database path was provided; GEO rules stay inert"),
        }

        if protect_process == 0 && !corduit::netstack::has_protect_callback() {
            error!("no outbound socket protection registered");
            return -7;
        }
        let mut session = StartingSession { committed: false };
        corduit::api::set_ohos_process_protected(protect_process != 0);
        corduit::api::set_ohos_vpn_fd(tun_fd);
        let fingerprint = corduit::crypto::hash::Sha256::digest(config.as_bytes());
        if let Err(error) =
            crate::engine_profile::change(|| crate::engine_profile::initialize(config))
        {
            error!("engine initialization failed: {error}");
            return -4;
        }
        if let Err(error) = restore_selections(&config_path) {
            error!("cannot restore VPN selectors: {error}");
            return -9;
        }
        if unsafe { arcadia_ohos_set_proxy_mode(mode) } != 0 {
            return -8;
        }
        if let Err(error) = crate::engine_profile::start() {
            error!("engine start failed: {error}");
            return -5;
        }
        match corduit::api::start_ohos_vpn() {
            Ok(true) => {
                crate::ohos_snapshot::installed(fingerprint);
                session.committed = true;
                info!("HarmonyOS packet path started on fd {tun_fd}");
                0
            }
            Ok(false) => {
                error!("HarmonyOS packet path refused to start (see the engine log above)");
                -6
            }
            Err(error) => {
                error!("HarmonyOS packet path failed: {error}");
                -6
            }
        }
    })
}

fn restore_selections(config_path: &str) -> Result<(), String> {
    let bytes = std::fs::read(format!("{config_path}.selections")).map_err(|e| e.to_string())?;
    let saved: std::collections::BTreeMap<String, String> =
        nextjson::from_slice(&bytes).map_err(|e| e.to_string())?;
    if saved.is_empty() {
        return Ok(());
    }
    for group in corduit::api::get_proxy_groups()? {
        if !matches!(group.group_type.as_str(), "selector" | "select") {
            continue;
        }
        // Subscriptions can remove a member between two sessions.
        if let Some(member) = saved.get(&group.tag)
            && group.proxies.contains(member)
            && select_member(group.tag, Some(member.clone())).as_ref() != Some(member)
        {
            return Err("selector did not retain its saved member".into());
        }
    }
    Ok(())
}

fn select_member(group: String, member: Option<String>) -> Option<String> {
    if let Some(member) = member
        && !corduit::api::select_proxy_in_group(group.clone(), member).ok()?
    {
        return None;
    }
    corduit::api::get_selected_proxy_in_group(group)
        .ok()
        .flatten()
}

/// Read the active member, optionally changing it first.
///
/// # Safety
/// `group` and non-null `member` must be NUL-terminated UTF-8. `receive` must
/// copy the result synchronously and must not retain the borrowed data.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn arcadia_ohos_selector(
    group: *const c_char,
    member: *const c_char,
    context: *mut std::ffi::c_void,
    receive: extern "C" fn(*mut std::ffi::c_void, *const u8, usize),
) -> c_int {
    guarded(|| {
        let Some(group) = (unsafe { read_cstr(group) }) else {
            return -2;
        };
        let choice = unsafe { read_cstr(member) };
        if !member.is_null() && choice.is_none() {
            return -2;
        }
        let Some(active) = select_member(group, choice) else {
            return -9;
        };
        receive(context, active.as_ptr(), active.len());
        0
    })
}

/// Execute a tracker operation inside the VPN process.
///
/// # Safety
/// The two strings must be NUL-terminated UTF-8. The receiver must copy the
/// reply before returning. Its buffer is owned by this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn arcadia_ohos_query(
    command: *const c_char,
    argument: *const c_char,
    context: *mut std::ffi::c_void,
    receive: extern "C" fn(*mut std::ffi::c_void, *const u8, usize),
) -> c_int {
    guarded(|| {
        let (Some(command), Some(argument)) = (unsafe { read_cstr(command) }, unsafe {
            read_cstr(argument)
        }) else {
            return -2;
        };
        let Some(reply) = crate::ohos_snapshot::query(&command, &argument) else {
            return -10;
        };
        receive(context, reply.as_ptr(), reply.len());
        0
    })
}

/// Query both workers in the process that owns the tunnel.
#[unsafe(no_mangle)]
pub extern "C" fn arcadia_ohos_running() -> c_int {
    guarded(|| {
        c_int::from(
            corduit::api::get_ohos_vpn_fd() >= 0
                && corduit::api::is_proxy_running() == Ok(true)
                && corduit::get_ohos_vpn_processor().is_some_and(|worker| worker.is_running()),
        )
    })
}

struct StartingSession {
    committed: bool,
}

impl Drop for StartingSession {
    fn drop(&mut self) {
        if !self.committed && arcadia_ohos_stop() != 0 {
            error!("failed to roll back HarmonyOS startup");
        }
    }
}

/// Stop both stages even if one fails. Keep the socket guard until the last dial.
#[unsafe(no_mangle)]
pub extern "C" fn arcadia_ohos_stop() -> c_int {
    crate::ohos_snapshot::clear();
    let engine = guarded(|| match corduit::api::stop_corduit() {
        Ok(()) => 0,
        Err(error) => {
            error!("HarmonyOS engine stop failed: {error}");
            -5
        }
    });
    let tunnel = guarded(|| match corduit::api::stop_ohos_vpn() {
        Ok(true) => 0,
        result => {
            error!("HarmonyOS packet path stop failed: {result:?}");
            -6
        }
    });
    crate::rule_index::invalidate();
    corduit::api::clear_ohos_vpn_fd();
    corduit::api::set_ohos_process_protected(false);
    engine.min(tunnel)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CString;

    #[test]
    fn an_unknown_proxy_mode_is_refused_without_touching_the_engine() {
        let mode = CString::new("globel").expect("no interior nul");
        assert_eq!(unsafe { arcadia_ohos_set_proxy_mode(mode.as_ptr()) }, -2);
    }

    #[test]
    fn a_null_proxy_mode_is_refused() {
        assert_eq!(unsafe { arcadia_ohos_set_proxy_mode(std::ptr::null()) }, -2);
    }

    #[test]
    fn a_negative_descriptor_is_refused_before_anything_else() {
        let config = CString::new("").expect("no interior nul");
        assert_eq!(
            unsafe {
                arcadia_ohos_start(
                    config.as_ptr(),
                    std::ptr::null(),
                    std::ptr::null(),
                    -1,
                    0,
                    std::ptr::null(),
                )
            },
            -2
        );
    }
}

/// Register (or clear, with a null pointer) the per-fd tunnel exemption.
///
/// The callback reaches `vpnConnection.protect` through the NAPI thread-safe
/// function the wrapper installed. Only an acknowledged exemption allows a
/// dial. Process-wide protection does not need a callback.
///
/// # Safety
///
/// `callback` must stay callable for as long as the engine runs; the NAPI
/// wrapper owns that lifetime.
#[unsafe(no_mangle)]
pub extern "C" fn arcadia_ohos_set_protect_callback(
    callback: Option<extern "C" fn(c_int) -> c_int>,
) -> c_int {
    guarded(|| match callback {
        Some(callback) => {
            corduit::netstack::set_protect_callback(move |fd| callback(fd) == 1);
            0
        }
        None => {
            corduit::netstack::clear_protect_callback();
            0
        }
    })
}

/// Apply a routing mode (`rule`/`global`/`direct`) to the running engine.
///
/// An unrecognised mode is refused (`-2`) instead of being folded into some
/// default: the caller asked for behaviour this build does not have, and
/// switching to a mode nobody requested is worse than saying so.
///
/// # Safety
///
/// `mode` must be a NUL-terminated UTF-8 string or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn arcadia_ohos_set_proxy_mode(mode: *const c_char) -> c_int {
    guarded(|| {
        let Some(mode) = (unsafe { read_cstr(mode) }) else {
            return -2;
        };
        let mode_int = match mode.to_ascii_lowercase().as_str() {
            "global" => 1,
            "direct" => 2,
            "rule" => 3,
            other => {
                error!("arcadia_ohos_set_proxy_mode: unknown mode '{other}'");
                return -2;
            }
        };
        match corduit::api::set_proxy_mode(mode_int) {
            Ok(()) if corduit::api::get_proxy_mode() == Ok(mode_int) => 0,
            Ok(()) => -1,
            Err(error) => {
                error!("proxy mode '{mode}' was rejected: {error}");
                -1
            }
        }
    })
}
