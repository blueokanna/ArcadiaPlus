//! Shared lifecycle and snapshot compatibility for the Corduit bridge.

use corduit::{CorduitError, api};
use parking_lot::Mutex;

static LIFECYCLE: Mutex<()> = Mutex::new(());

// A network change interrupts even a hosts lookup. Keep tests that depend on
// a stable network or VPN profile isolated from tests that replace either.
#[cfg(test)]
pub(crate) static NETWORK_TEST_LOCK: Mutex<()> = Mutex::new(());

/// Called on a platform worker in the process that owns the sockets. Legacy
/// builds expose the same host ABI but lack the Corduit notification method.
#[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos", test))]
#[unsafe(no_mangle)]
pub extern "C" fn arcadia_network_changed() -> i32 {
    notify_network_change(c"{}")
}

#[cfg(any(target_os = "android", target_env = "ohos", test))]
use crate::portable::physical_dns;

#[cfg(any(target_os = "android", target_env = "ohos", test))]
pub(crate) fn clear_physical_dns() -> i32 {
    notify_network_change(c"{\"system_dns\":[]}")
}

#[cfg(any(target_os = "android", target_env = "ohos", test))]
pub(crate) fn physical_network_changed(addresses: &str) -> i32 {
    let ips = physical_dns(addresses);
    if ips.is_empty() {
        return clear_physical_dns();
    }
    let args = nextjson::json!({"system_dns": ips});
    let Ok(json) = nextjson::to_string(&args) else {
        return -1;
    };
    let Ok(input) = std::ffi::CString::new(json) else {
        return -1;
    };
    notify_network_change(&input)
}

#[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos", test))]
fn notify_network_change(input: &std::ffi::CStr) -> i32 {
    std::panic::catch_unwind(|| {
        if !corduit::rpc::CORDUIT_METHODS.contains(&"notify_network_change") {
            return 0;
        }
        let status = unsafe {
            let result =
                corduit::ffi::corduit_call(c"notify_network_change".as_ptr(), input.as_ptr());
            corduit::ffi::corduit_string_free(result.data);
            result.code
        };
        if status != 0 {
            tracing::warn!(status, "Corduit could not refresh the physical network");
        }
        status
    })
    .unwrap_or(-1)
}

pub(crate) fn start() -> Result<(), CorduitError> {
    let _lifecycle = LIFECYCLE.lock();
    api::start_corduit()
}

pub(crate) fn change<T, E>(operation: impl FnOnce() -> Result<T, E>) -> Result<T, E> {
    let _lifecycle = LIFECYCLE.lock();
    operation().inspect(|_| crate::rule_index::invalidate())
}

pub(crate) fn test(json: String) -> Result<bool, CorduitError> {
    check_outbound_wire(&json)?;
    api::test_config(json)
}

pub(crate) fn initialize(json: String) -> Result<(), CorduitError> {
    check_outbound_wire(&json)?;
    api::initialize_corduit(json)
}

pub(crate) fn reload(json: String) -> Result<(), CorduitError> {
    check_outbound_wire(&json)?;
    api::reload_corduit(json)
}

pub(crate) fn latency(tag: String, url: String, timeout_ms: u64) -> Result<u64, String> {
    if tag.is_empty() || tag.len() > 2048 || url.len() > 8192 || !(1..=60_000).contains(&timeout_ms)
    {
        return Err("invalid".into());
    }
    api::test_proxy_latency_dto(tag, url, timeout_ms).map_err(|error| probe_failure(&error))
}

fn probe_failure(error: &str) -> String {
    if let Some((_, code)) = error.rsplit_once("Probe returned HTTP ")
        && let Ok(status) = code.parse::<u16>()
        && (400..600).contains(&status)
    {
        return format!("http:{status}");
    }
    let error = error.to_ascii_lowercase();
    // Corduit sets a deadline on blocking probe I/O. Socket timeouts can
    // surface as WouldBlock, with the OS code preserved in Corduit's string.
    let probe_io = [
        "probe status read failed:",
        "probe write failed:",
        "probe tls handshake failed:",
        "invalid interim probe head:",
    ]
    .iter()
    .any(|context| error.contains(context));
    let socket_timeout = probe_io
        && (error.ends_with("would block")
            || error
                .strip_suffix(')')
                .and_then(|message| message.rsplit_once(" (os error "))
                .and_then(|(_, code)| code.parse().ok())
                .map(std::io::Error::from_raw_os_error)
                .is_some_and(|error| error.kind() == std::io::ErrorKind::WouldBlock));
    if socket_timeout
        || error.contains("timed out")
        || error.contains("timeout")
        || error.contains("deadline exceeded")
    {
        "timeout"
    } else if error.contains("certificate") || error.contains("trusted root") {
        "certificate"
    } else if error.contains("dns") || error.contains("resolv") {
        "dns"
    } else if error.contains("authentication") || error.contains("407 proxy") {
        "authentication"
    } else if error.contains("tls") {
        "tls"
    } else if error.contains("refused") {
        "refused"
    } else if error.contains("unreachable") || error.contains("no route") {
        "unreachable"
    } else if error.contains("not found") || error.contains("not initialized") {
        "unavailable"
    } else {
        "transport"
    }
    .into()
}

/// A legacy `relay` snapshot may have used failover. Ordered chains stored
/// by ArcadiaPlus use `relay-chain`, which Corduit recognizes explicitly.
pub(crate) fn check_outbound_wire(json: &str) -> Result<(), CorduitError> {
    let escaped = json.contains("\\u");
    if api::get_version() == "Corduit v0.4.9"
        && (escaped || json.contains("\"sniffer\"") || json.contains("\"dns\""))
    {
        check_legacy_settings(json)?;
    }
    if !escaped
        && !json
            .as_bytes()
            .windows(7)
            .any(|word| word.eq_ignore_ascii_case(b"\"relay\""))
    {
        return Ok(());
    }
    #[derive(nextjson::NsonDeserialize)]
    struct Profile {
        outbounds: Vec<Outbound>,
    }
    #[derive(nextjson::NsonDeserialize)]
    struct Outbound {
        outbound_type: String,
    }
    let profile: Profile = nextjson::from_str(json.trim_start_matches('\u{feff}'))
        .map_err(|_| CorduitError::Config("Invalid outbound declarations".into()))?;
    if profile
        .outbounds
        .iter()
        .any(|outbound| outbound.outbound_type.eq_ignore_ascii_case("relay"))
    {
        return Err(CorduitError::Config(
            "Legacy relay snapshot is unsafe. Reopen the original profile to rebuild its relay chain".into(),
        ));
    }
    Ok(())
}

// Old decoders accept unknown general settings. Reject them before a reload
// can replace the active profile with one missing its routing policy.
fn check_legacy_settings(json: &str) -> Result<(), CorduitError> {
    #[derive(nextjson::NsonDeserialize)]
    struct General {
        sniffer: Option<nextjson::Value>,
    }
    #[derive(nextjson::NsonDeserialize)]
    struct Dns {
        ipv6: Option<bool>,
        aliases: Option<nextjson::Value>,
        nameservers: Option<Vec<String>>,
        #[njson(alias = "nameserver-policy")]
        nameserver_policy: Option<nextjson::Value>,
        #[njson(alias = "use-local-host-item-for-proxy")]
        use_local_host_item_for_proxy: Option<bool>,
        #[njson(alias = "encrypted-dns-follow-outbound-mode")]
        encrypted_dns_follow_outbound_mode: Option<bool>,
        #[njson(alias = "concurrent-encrypted-dns")]
        concurrent_encrypted_dns: Option<bool>,
    }
    #[derive(nextjson::NsonDeserialize)]
    struct Profile {
        sniffer: Option<nextjson::Value>,
        general: Option<General>,
        dns: Option<Dns>,
    }
    let profile: Profile = nextjson::from_str(json.trim_start_matches('\u{feff}'))
        .map_err(|_| CorduitError::Config("Invalid profile settings".into()))?;
    if profile.sniffer.is_some() || profile.general.is_some_and(|s| s.sniffer.is_some()) {
        return Err(CorduitError::Config(
            "Sniffer settings require Corduit 0.5.0 or later".into(),
        ));
    }
    if profile.dns.is_some_and(|dns| {
        let physical = |s: &str| s.trim() == "system://physical";
        dns.ipv6 == Some(false)
            || dns.aliases.is_some()
            || dns.nameservers.iter().flatten().any(|s| physical(s))
            || dns
                .nameserver_policy
                .as_ref()
                .and_then(|v| v.as_object())
                .is_some_and(|map| {
                    map.iter().any(|(_, group)| {
                        group.as_str().is_some_and(physical)
                            || group.as_array().is_some_and(|items| {
                                items.iter().any(|v| v.as_str().is_some_and(physical))
                            })
                    })
                })
            || dns.use_local_host_item_for_proxy == Some(true)
            || dns.encrypted_dns_follow_outbound_mode == Some(true)
            || dns.concurrent_encrypted_dns == Some(true)
    }) {
        return Err(CorduitError::Config(
            "This DNS policy requires Corduit 0.5.0 or later".into(),
        ));
    }
    Ok(())
}

#[cfg(test)]
#[test]
fn blocking_probe_io_reports_socket_deadlines() {
    let would_block = if cfg!(windows) {
        10035
    } else if cfg!(target_vendor = "apple") {
        35
    } else {
        11
    };
    let error = std::io::Error::from_raw_os_error(would_block);
    assert_eq!(
        probe_failure(&format!("Probe status read failed: Io: {error}")),
        "timeout"
    );
    assert_eq!(
        probe_failure("Probe write failed: operation would block"),
        "timeout"
    );
    assert_eq!(probe_failure(&format!("DNS lookup failed: {error}")), "dns");
    assert_eq!(
        probe_failure("Probe status read failed: connection reset"),
        "transport"
    );
    assert_eq!(probe_failure("Probe returned HTTP 503"), "http:503");
}

#[cfg(test)]
#[test]
fn physical_snapshot_can_be_replaced_and_cleared() {
    let _guard = NETWORK_TEST_LOCK.lock();
    assert_eq!(
        physical_dns(
            "198.18.0.2,::ffff:198.18.0.2,fd7a:115c:a1e0::2,fd7a:115c:a1e0:1::2,::1,10.0.0.53,::ffff:10.0.0.53,fe80::1%3,2001:db8::1"
        ),
        ["10.0.0.53", "2001:db8::1"]
    );
    assert_eq!(
        physical_network_changed("10.0.0.53,::ffff:10.0.0.53,::1,fe80::1%3,2001:db8::1"),
        0
    );
    assert_eq!(physical_network_changed(""), 0);
    assert_eq!(arcadia_network_changed(), 0);
}

#[cfg(test)]
#[test]
fn dns_policy_is_checked_before_legacy_restart_or_reload() {
    for setting in [
        r#""ipv6":false"#,
        r#""aliases":{"entry.test":"real.test"}"#,
        r#""nameservers":["system://physical"]"#,
        r#""nameserver_policy":{"example.test":["system://physical"]}"#,
        r#""use-local-host-item-for-proxy":true"#,
        r#""encrypted_dns_follow_outbound_mode":true"#,
        r#""concurrent-encrypted-dns":true"#,
        r#""concurrent_\u0065ncrypted_dns":true"#,
    ] {
        let json = format!(r#"{{"dns":{{{setting}}},"outbounds":[]}}"#);
        assert!(check_legacy_settings(&json).is_err());
        assert_eq!(
            check_outbound_wire(&json).is_ok(),
            api::get_version() != "Corduit v0.4.9"
        );
    }
    check_legacy_settings(
        r#"{"general":{"ipv6":false},"dns":{"ipv6":true,"concurrent_encrypted_dns":false}}"#,
    )
    .unwrap();
}

#[cfg(test)]
#[test]
fn sniffer_settings_are_never_silently_discarded() {
    for json in [
        r#"{"general":{"sniffer":{"enable":false}},"outbounds":[]}"#,
        r#"{"general":{"sniff\u0065r":{}},"outbounds":[]}"#,
        r#"{"sniffer":{},"outbounds":[]}"#,
    ] {
        assert!(check_legacy_settings(json).is_err());
        assert_eq!(
            check_outbound_wire(json).is_ok(),
            api::get_version() != "Corduit v0.4.9"
        );
    }
    check_legacy_settings(r#"{"general":{"sniffer":null},"outbounds":[{"tag":"sniffer"}]}"#)
        .unwrap();
}

#[cfg(test)]
#[test]
fn legacy_relay_wire_is_rejected_even_in_restart_snapshots() {
    for spelling in ["relay", "ReLaY", r"rel\u0061y"] {
        let json = format!(r#"{{"outbounds":[{{"outbound_type":"{spelling}"}}]}}"#);
        assert!(check_outbound_wire(&json).is_err());
    }
    check_outbound_wire(r#"{"outbounds":[{"outbound_type":"relay-chain","tag":"relay"}]}"#)
        .unwrap();
    check_outbound_wire(r#"{"outbounds":[{"outbound_type":"wireguard","tag":"relay"}]}"#).unwrap();
}
