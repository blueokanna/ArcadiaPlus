//! Android `VpnService` JNI entry points.
//!
//! Kotlin loads `librust_lib_arcadiaplus.so` and calls
//! `ArcadiaPlusVpnService.nativeInitRustBridge()` / `nativeClearRustBridge()`;
//! both symbols are bound to that class name and library stem, so they stay
//! here.
//!
//! Everything behind them — pinning the `JavaVM` and the service reference,
//! installing the netstack `protect(fd)` callback, and the readiness checks
//! `start_android_vpn` performs before packet processing starts — belongs to
//! corduit. Forwarding instead of mirroring that state keeps exactly one JNI
//! state machine in the process, and it is the one the engine can see.

#![cfg(target_os = "android")]

use jni::EnvUnowned;
use jni::Outcome;
use jni::objects::JObject;
use jni::objects::JString;
use jni::sys::{jboolean, jint, jlongArray, jstring};
use std::panic::{AssertUnwindSafe, catch_unwind};

/// The service also receives these events when there is no Flutter activity.
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeNetworkChanged(
    mut env: EnvUnowned<'_>,
    _service: JObject<'_>,
    addresses: JString<'_>,
) -> jboolean {
    let delivered = catch_unwind(AssertUnwindSafe(|| {
        let addresses = env
            .with_env(|env| addresses.try_to_string(env))
            .into_outcome();
        match addresses {
            Outcome::Ok(text) => crate::engine_profile::physical_network_changed(&text) == 0,
            _ => false,
        }
    }))
    .unwrap_or(false);
    if !delivered {
        crate::engine_profile::clear_physical_dns();
    }
    delivered
}

/// Cumulative bytes read from and written to this TUN, including live flows.
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeTrafficTotals(
    mut env: EnvUnowned<'_>,
    _service: JObject<'_>,
) -> jlongArray {
    catch_unwind(AssertUnwindSafe(|| {
        let processor = corduit::get_android_vpn_processor()?;
        let stats = processor.stats().snapshot();
        match env
            .with_env(|env| {
                let totals = [stats.bytes_received, stats.bytes_sent]
                    .map(|n| i64::try_from(n).unwrap_or(i64::MAX));
                traffic_array(env, &totals)
            })
            .into_outcome()
        {
            Outcome::Ok(array) => Some(array),
            _ => None,
        }
    }))
    .ok()
    .flatten()
    .unwrap_or(std::ptr::null_mut())
}

// Android defines jboolean as a byte. On ARM64 the optimized jni-sys bool
// check can read nonzero upper bits after a successful array operation.
// Query the actual pending throwable and keep the notification optional.
fn traffic_array(env: &mut jni::Env, totals: &[i64; 2]) -> jni::errors::Result<jlongArray> {
    if env.exception_occurred().is_some() {
        return Err(jni::errors::Error::JavaException);
    }
    let raw = env.get_raw();
    // SAFETY: This is the calling thread's JNI frame. The returned array is
    // a local reference handed directly back to the Java caller.
    let array = unsafe { ((**raw).v1_1.NewLongArray)(raw, 2) };
    if !array.is_null() && env.exception_occurred().is_none() {
        // SAFETY: Both the source and the new long[] contain two jlongs.
        unsafe { ((**raw).v1_1.SetLongArrayRegion)(raw, array, 0, 2, totals.as_ptr()) };
        if env.exception_occurred().is_none() {
            return Ok(array);
        }
    }
    env.exception_clear();
    Err(jni::errors::Error::JavaException)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeConfigFingerprint(
    mut env: EnvUnowned<'_>,
    _service: JObject<'_>,
) -> jstring {
    catch_unwind(AssertUnwindSafe(|| {
        let digest = crate::vpn_resume::fingerprint()?;
        match env
            .with_env(|env| env.new_string(digest).map(|value| value.into_raw()))
            .into_outcome()
        {
            Outcome::Ok(value) => Some(value),
            _ => None,
        }
    }))
    .ok()
    .flatten()
    .unwrap_or(std::ptr::null_mut())
}

/// Called by `ArcadiaPlusVpnService` when the service starts.
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeInitRustBridge<
    'local,
>(
    env: EnvUnowned<'local>,
    vpn_service: JObject<'local>,
) -> jboolean {
    corduit::android_jni::Java_com_blueokanna_corduit_CorduitVpnService_nativeInitRustBridge(
        env,
        vpn_service,
    );
    corduit::android_jni::is_jni_initialized() && corduit::netstack::has_protect_callback()
}

/// Called by `ArcadiaPlusVpnService` when the service stops.
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeClearRustBridge<
    'local,
>(
    env: EnvUnowned<'local>,
    vpn_service: JObject<'local>,
) -> jboolean {
    // Keep protection installed while the packet worker might still dial.
    // The service retries an incomplete teardown before opening a successor.
    if !matches!(catch_unwind(corduit::api::stop_android_vpn), Ok(Ok(true))) {
        return false;
    }
    corduit::android_jni::Java_com_blueokanna_corduit_CorduitVpnService_nativeClearRustBridge(
        env,
        vpn_service,
    );
    !corduit::android_jni::is_jni_initialized() && !corduit::netstack::has_protect_callback()
}

/// Full disconnects run under the Android service's ownership check. A
/// capture-only switch leaves the proxy and recursive listener running.
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeStopProxy(
    _env: EnvUnowned<'_>,
    _service: JObject<'_>,
) -> jboolean {
    let engine = catch_unwind(|| {
        crate::engine_profile::change(|| {
            crate::vpn_resume::disarm();
            corduit::api::stop_corduit()
        })
    });
    let dns = catch_unwind(crate::recursive_dns::stop);
    matches!(engine, Ok(Ok(()))) && matches!(dns, Ok(Ok(())))
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeStartRootDns(
    _env: EnvUnowned<'_>,
    _service: JObject<'_>,
) -> jint {
    catch_unwind(|| crate::android_dns::start().map(jint::from).unwrap_or(-1)).unwrap_or(-1)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeStopRootDns(
    _env: EnvUnowned<'_>,
    _service: JObject<'_>,
) -> jboolean {
    catch_unwind(crate::android_dns::stop).is_ok()
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeResolveProbeHost(
    mut env: EnvUnowned<'_>,
    _service: JObject<'_>,
    host: JString<'_>,
    dns: JString<'_>,
) -> jstring {
    let outcome = catch_unwind(AssertUnwindSafe(|| {
        env.with_env(|env| {
            let host = host.try_to_string(env)?;
            let config = dns.try_to_string(env)?;
            let Some(ips) = crate::android_dns::probe_addresses(&host, &config) else {
                return Ok(std::ptr::null_mut());
            };
            env.new_string(ips).map(|value| value.into_raw())
        })
        .into_outcome()
    }));
    match outcome {
        Ok(Outcome::Ok(value)) => value,
        _ => std::ptr::null_mut(),
    }
}

/// Bind the Corduit transparent TCP listener used by the Android root backend.
/// The firewall transaction stays in Kotlin, while this call owns only the
/// engine-side socket and relay path.
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeStartRootTransparentProxy(
    _env: EnvUnowned<'_>,
    _service: JObject<'_>,
) -> jint {
    catch_unwind(|| match corduit::api::start_root_transparent_proxy() {
        Ok(port) => jint::from(port),
        Err(error) => {
            tracing::error!("Cannot start Corduit transparent listener: {error}");
            -1
        }
    })
    .unwrap_or(-1)
}

/// Stop only the Corduit root transparent listener. The configured engine is
/// left alive so the caller can roll back to the ordinary Android VpnService.
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeStopRootTransparentProxy(
    _env: EnvUnowned<'_>,
    _service: JObject<'_>,
) -> jboolean {
    catch_unwind(|| match corduit::api::stop_root_transparent_proxy() {
        Ok(()) => true,
        Err(error) => {
            tracing::error!("Cannot stop Corduit transparent listener: {error}");
            false
        }
    })
    .unwrap_or(false)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeForgetSession(
    _env: EnvUnowned<'_>,
    _service: JObject<'_>,
) {
    let _ = catch_unwind(crate::vpn_resume::disarm);
}

fn session_path(mut env: EnvUnowned<'_>, path: JString<'_>, restore: bool) -> jboolean {
    let outcome = catch_unwind(AssertUnwindSafe(|| {
        env.with_env(|env| {
            let path = path.try_to_string(env)?;
            crate::api::init_app();
            let result = if restore {
                crate::vpn_resume::restore(std::path::Path::new(&path))
            } else {
                crate::vpn_resume::arm(std::path::Path::new(&path))
            };
            if let Err(error) = &result {
                tracing::error!("VPN restart state failed: {error}");
            }
            Ok::<bool, jni::errors::Error>(result.is_ok())
        })
        .into_outcome()
    }));
    matches!(outcome, Ok(Outcome::Ok(true)))
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeSaveSession(
    env: EnvUnowned<'_>,
    _service: JObject<'_>,
    path: JString<'_>,
) -> jboolean {
    session_path(env, path, false)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeRestoreSession(
    env: EnvUnowned<'_>,
    _service: JObject<'_>,
    path: JString<'_>,
) -> jboolean {
    session_path(env, path, true)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_blueokanna_arcadiaplus_ArcadiaPlusVpnService_nativeStartPackets(
    _env: EnvUnowned<'_>,
    _service: JObject<'_>,
    fd: jint,
    mode: jint,
) -> jboolean {
    catch_unwind(|| {
        if fd < 0 || !corduit::android_jni::is_jni_initialized() {
            return false;
        }
        let mode = match mode {
            // Sticky restart uses the router mode restored from the snapshot.
            0 => corduit::api::get_android_proxy_mode(),
            1 => "global".to_owned(),
            2 => "direct".to_owned(),
            3 => "rule".to_owned(),
            _ => return false,
        };
        corduit::api::set_android_vpn_fd(fd);
        corduit::api::set_android_proxy_mode(mode);
        corduit::api::start_android_vpn().unwrap_or(false)
    })
    .unwrap_or(false)
}
