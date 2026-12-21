//! The FFI surface: one corduit call in, one async Dart future out.
//!
//! corduit's API is synchronous; Dart's FFI contract here is not. Every
//! entry point therefore funnels through [`run`], which moves the work to
//! a blocking worker thread so a `start_proxy` that takes a second, or a
//! latency probe that takes ten, can never stall the Flutter isolate or
//! the async executor.
//!
//! The function set, names and argument order mirror `corduit::api`
//! exactly — this file is a flattening, not a redesign.

use flutter_rust_bridge::frb;

use corduit as engine;

use crate::recursive_dns;
use crate::types::*;

#[cfg(windows)]
static WINDOWS_MODE_CHANGE: parking_lot::Mutex<()> = parking_lot::Mutex::new(());

// Windows tunnel startup also applies its requested mode. Serialize it with
// explicit changes so a delayed start cannot overwrite a later selection.
fn mode_operation<T>(operation: impl FnOnce() -> T) -> T {
    #[cfg(windows)]
    let _change = WINDOWS_MODE_CHANGE.lock();
    operation()
}

/// Dispatch a corduit call onto a blocking worker.
///
/// The engine's error type is stringified at the boundary; a panicking
/// worker surfaces as an error string rather than taking the bridge down
/// with it.
pub(crate) async fn run<T, E, F>(job: F) -> std::result::Result<T, String>
where
    F: FnOnce() -> std::result::Result<T, E> + Send + 'static,
    E: std::fmt::Display + Send + 'static,
    T: Send + 'static,
{
    match tokio::task::spawn_blocking(job).await {
        Ok(Ok(value)) => Ok(value),
        Ok(Err(error)) => Err(error.to_string()),
        Err(join_error) => Err(format!("corduit worker terminated: {join_error}")),
    }
}

// ============== Lifecycle ==============

/// `flutter_rust_bridge` entry point: installs tracing and panic capture once.
///
/// The subscriber is installed here rather than through `corduit::api::init_app`
/// because corduit's installer runs once per process and cannot change the
/// level afterwards — see [`crate::logging`]. Process environment variables are
/// left alone: backtrace capture uses the environment the app started with, and
/// mutating it after worker threads exist is a data race dressed as
/// configuration.
#[frb(init)]
pub fn init_app() {
    recurse_x::observation::configure(256);
    let _ = crate::logging::init(crate::logging::LogFilter::UpTo(tracing::Level::INFO));
    static PANIC_CAPTURE: std::sync::Once = std::sync::Once::new();
    PANIC_CAPTURE.call_once(flutter_rust_bridge::PanicBacktrace::setup);
}

/// Install the Geo database the engine's `GEOIP` and `GEOSITE` rules match
/// against.
///
/// corduit resolves `Country.mmdb`, `geoip.dat` and `geosite.dat` from
/// `CORDUIT_GEOIP_DB` / `CORDUIT_GEOSITE_DB`, or from next to the running
/// executable. Neither applies to a Flutter app: the asset bundle is sealed
/// inside the APK / `.app` / install directory. The Dart side unpacks the
/// bundled database to a real path and registers it here, which must happen
/// before [`initialize_corduit`] — that call is where the router builds its
/// matcher, and both rule families stay inert without a database.
///
/// Any of the three shapes is accepted; the content decides which of the
/// engine's two halves it feeds. The file is validated by installing it, so one
/// the engine cannot read is an error now instead of a log line during start-up.
#[frb]
pub async fn set_geoip_database_path(path: String) -> std::result::Result<(), String> {
    run(move || {
        let database = std::path::Path::new(&path);
        // The engine's own installer is the only authority on whether the
        // router will use this file, so the check *is* the install.
        let kind = match crate::geo_database::install(database) {
            Ok(kind) => kind,
            Err(error) => {
                tracing::warn!("GEOIP and GEOSITE rules stay inert: {error}");
                return Err(error);
            }
        };
        tracing::info!("Geo database registered as {}: {path}", kind.as_str());
        #[cfg(any(target_os = "android", test))]
        crate::vpn_resume::geoip(path);
        Ok::<(), String>(())
    })
    .await
}

/// Check a downloaded Clash MRS before replacing the last usable provider.
#[frb]
pub async fn validate_mrs(bytes: Vec<u8>, behavior: String) -> Result<u32, String> {
    run(move || {
        let rules = engine::engine::ruleset::mrs::decode(&bytes).map_err(|e| e.to_string())?;
        let [rule] = rules.as_slice() else {
            return Err("Expected one MRS domain or address set".to_string());
        };
        let entries = match behavior.as_str() {
            "domain" => rule.domains.as_ref().map(|domains| domains.len()),
            "ipcidr" => rule.ip_cidr.as_ref().map(|ranges| ranges.range_count()),
            _ => None,
        };
        entries
            .filter(|count| *count > 0)
            .and_then(|count| u32::try_from(count).ok())
            .ok_or_else(|| format!("MRS payload has no entries for declared behavior {behavior}"))
    })
    .await
}

/// Validate an intact sing-box binary provider before cache publication.
/// Classical counts top-level rules. Typed sets count encoded keys or ranges.
#[frb]
pub async fn validate_srs(bytes: Vec<u8>, behavior: String) -> Result<u32, String> {
    run(move || {
        if bytes.len() > 32 * 1024 * 1024 {
            return Err("SRS exceeds the 32 MiB input limit".to_string());
        }
        let rules = engine::engine::ruleset::srs::decode(&bytes).map_err(|e| e.to_string())?;
        let mut count = 0_usize;
        for rule in &rules {
            let typed = !rule.invert && rule.logical.is_none() && rule.condition_count() == 1;
            let entries = match behavior.as_str() {
                "classical" => Some(1),
                "domain" if typed => rule.domains.as_ref().map(|set| set.len()),
                "ipcidr" if typed => rule.ip_cidr.as_ref().map(|set| set.range_count()),
                _ => None,
            }
            .ok_or_else(|| {
                "SRS conditions differ from the declared behavior. Use classical for compound rules"
                    .to_string()
            })?;
            count = count
                .checked_add(entries)
                .filter(|n| *n <= 1 << 21)
                .ok_or_else(|| "SRS entry count exceeds the provider limit".to_string())?;
        }
        if count == 0 {
            return Err("Empty SRS rule set".to_string());
        }
        Ok(count as u32)
    })
    .await
}

/// Older saved engine profiles may predate the explicit relay-chain wire type.
/// Reject the ambiguous spelling even on a newer engine so switching builds
/// never changes the route taken by an existing snapshot.
pub(crate) fn check_outbound_wire(json: &str) -> Result<(), engine::CorduitError> {
    let contains_type = |name: &[u8]| {
        json.as_bytes()
            .windows(name.len())
            .any(|s| s.eq_ignore_ascii_case(name))
    };
    let legacy = !supports_corduit_048(&engine::api::get_version());
    if !json.contains("\\u")
        && !contains_type(b"\"relay\"")
        && !(legacy && contains_type(b"\"wireguard\""))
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
    let profile: Profile = nextjson::from_str(json)
        .map_err(|_| engine::CorduitError::Config("Invalid outbound declarations".into()))?;
    if legacy
        && profile
            .outbounds
            .iter()
            .any(|o| o.outbound_type.eq_ignore_ascii_case("wireguard"))
    {
        return Err(engine::CorduitError::Config("WireGuard requires Corduit 0.4.8 or newer for interoperable handshakes and TCP sessions".into()));
    }
    if profile
        .outbounds
        .iter()
        .any(|o| o.outbound_type.eq_ignore_ascii_case("relay"))
    {
        return Err(engine::CorduitError::Config("Legacy relay snapshot is unsafe. Reopen the original profile with a chain-capable engine".into()));
    }
    Ok(())
}

fn supports_corduit_048(version: &str) -> bool {
    let mut parts = version
        .split(|character: char| !character.is_ascii_digit() && character != '.')
        .find(|part| part.split('.').count() >= 3)
        .unwrap_or_default()
        .split('.');
    let Some(major) = parts.next().and_then(|part| part.parse::<u32>().ok()) else {
        return false;
    };
    let Some(minor) = parts.next().and_then(|part| part.parse::<u32>().ok()) else {
        return false;
    };
    let Some(patch) = parts.next().and_then(|part| part.parse::<u32>().ok()) else {
        return false;
    };
    (major, minor, patch) >= (0, 4, 8)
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
}

#[test]
fn legacy_wireguard_snapshots_are_not_started_or_probed() {
    let legacy = !supports_corduit_048(&engine::api::get_version());
    for ty in ["wireguard", "WiReGuard", r"wireg\u0075ard"] {
        let doc = format!(r#"{{"outbounds":[{{"outbound_type":"{ty}"}}]}}"#);
        assert_eq!(check_outbound_wire(&doc).is_err(), legacy);
    }
    check_outbound_wire(r#"{"outbounds":[{"outbound_type":"direct","tag":"wireguard"}]}"#).unwrap();
}

/// Validate a config without starting anything.
#[frb]
pub async fn test_config(config_json: String) -> std::result::Result<bool, String> {
    run(move || crate::engine_profile::test(config_json)).await
}

/// Build the engine from a JSON config. Does not start listeners.
#[frb]
pub async fn initialize_corduit(config_json: String) -> std::result::Result<(), String> {
    run(move || {
        #[cfg(any(target_os = "android", test))]
        let resume_config = config_json.clone();
        crate::engine_profile::initialize(config_json)?;
        crate::rule_index::invalidate();
        #[cfg(any(target_os = "android", test))]
        crate::vpn_resume::configuration(resume_config);
        Ok::<(), String>(())
    })
    .await
}

/// Start listeners, outbounds and the DNS server.
#[frb]
pub async fn start_corduit() -> std::result::Result<(), String> {
    run(crate::engine_profile::start).await
}

/// Stop the engine and release every listener it owns.
#[frb]
pub async fn stop_corduit() -> std::result::Result<(), String> {
    run(|| crate::engine_profile::stop().inspect(|_| crate::rule_index::invalidate())).await
}

/// Replace the running config.
#[frb]
pub async fn reload_corduit(config_json: String) -> std::result::Result<(), String> {
    run(move || {
        #[cfg(target_os = "android")]
        crate::android_dns::check_reload(&config_json).map_err(|error| error.to_string())?;
        #[cfg(any(target_os = "android", test))]
        let resume_config = config_json.clone();
        crate::engine_profile::reload(config_json)?;
        crate::rule_index::invalidate();
        #[cfg(any(target_os = "android", test))]
        crate::vpn_resume::configuration(resume_config);
        Ok::<(), String>(())
    })
    .await
}

/// Engine status snapshot.
#[frb]
pub async fn get_corduit_status() -> std::result::Result<ProxyStatus, String> {
    run(|| {
        engine::api::get_corduit_status().map(|value| {
            let mut status = ProxyStatus::from(value);
            // Corduit 0.4.8 also counts retained Android UDP mappings. Keep the
            // dashboard on the same registry as the live connection list.
            status.connection_count = engine::engine::global_tracker().active_count() as u32;
            status
        })
    })
    .await
}

// ============== Proxy control ==============

/// Start the engine straight from a config document.
///
/// Corduit accepts native and Clash-shaped JSON or YAML here.
#[frb]
pub async fn start_proxy_from_yaml(yaml_config: String) -> std::result::Result<(), String> {
    run(move || {
        let _lifecycle = crate::engine_profile::LIFECYCLE.lock();
        engine::api::start_proxy_from_yaml(yaml_config).inspect(|_| crate::rule_index::invalidate())
    })
    .await
}

/// Start the engine from a Corduit profile file.
#[frb]
pub async fn start_proxy_from_file(config_path: String) -> std::result::Result<(), String> {
    run(move || {
        let _lifecycle = crate::engine_profile::LIFECYCLE.lock();
        engine::api::start_proxy_from_file(config_path).inspect(|_| crate::rule_index::invalidate())
    })
    .await
}

#[frb]
pub async fn stop_proxy() -> std::result::Result<(), String> {
    stop_corduit().await
}

#[frb]
pub async fn is_proxy_running() -> std::result::Result<bool, String> {
    run(|| engine::api::is_proxy_running()).await
}

/// Replace the running config from a native or Clash-shaped profile.
#[frb]
pub async fn reload_config_from_yaml(yaml_config: String) -> std::result::Result<(), String> {
    run(move || {
        let _lifecycle = crate::engine_profile::LIFECYCLE.lock();
        engine::api::reload_config_from_yaml(yaml_config)
            .inspect(|_| crate::rule_index::invalidate())
    })
    .await
}

/// Replace the running config from a Corduit profile file.
#[frb]
pub async fn reload_config_from_file(config_path: String) -> std::result::Result<(), String> {
    run(move || {
        let _lifecycle = crate::engine_profile::LIFECYCLE.lock();
        engine::api::reload_config_from_file(config_path)
            .inspect(|_| crate::rule_index::invalidate())
    })
    .await
}

#[frb]
pub async fn set_proxy_mode(mode: i32) -> std::result::Result<(), String> {
    run(move || {
        mode_operation(|| engine::api::set_proxy_mode(mode))?;
        #[cfg(any(target_os = "android", test))]
        crate::vpn_resume::changed();
        Ok::<(), String>(())
    })
    .await
}

#[frb]
pub async fn get_proxy_mode() -> std::result::Result<i32, String> {
    run(|| engine::api::get_proxy_mode()).await
}

// ============== Proxies & groups ==============

#[frb]
pub async fn get_proxies() -> std::result::Result<Vec<ProxyInfoDto>, String> {
    run(|| engine::api::get_proxies().map(|proxies| convert_vec(proxies))).await
}

#[frb]
pub async fn get_proxy_groups() -> std::result::Result<Vec<ProxyGroupDto>, String> {
    run(|| engine::api::get_proxy_groups().map(|groups| convert_vec(groups))).await
}

#[frb]
pub async fn select_proxy(group_tag: String, proxy_tag: String) -> std::result::Result<(), String> {
    run(move || {
        engine::api::select_proxy(group_tag, proxy_tag)?;
        #[cfg(any(target_os = "android", test))]
        crate::vpn_resume::changed();
        Ok::<(), String>(())
    })
    .await
}

#[frb]
pub async fn select_proxy_in_group(
    group_name: String,
    proxy_name: String,
) -> std::result::Result<bool, String> {
    run(move || {
        let selected = engine::api::select_proxy_in_group(group_name, proxy_name)?;
        #[cfg(any(target_os = "android", test))]
        if selected {
            crate::vpn_resume::changed();
        }
        Ok::<bool, engine::CorduitError>(selected)
    })
    .await
}

#[frb]
pub async fn get_selected_proxy_in_group(
    group_name: String,
) -> std::result::Result<Option<String>, String> {
    run(move || engine::api::get_selected_proxy_in_group(group_name)).await
}

// ============== Latency probes ==============

/// Round-trip to `test_url` through the named outbound; returns millis.
#[frb]
pub async fn test_proxy_latency_dto(
    tag: String,
    test_url: String,
    timeout_ms: u64,
) -> std::result::Result<u64, String> {
    run(move || engine::api::test_proxy_latency_dto(tag, test_url, timeout_ms)).await
}

#[frb]
pub async fn test_all_proxies_latency(
    test_url: String,
    timeout_ms: u64,
) -> std::result::Result<Vec<ProxyLatencyDto>, String> {
    run(move || engine::api::test_all_proxies_latency(test_url, timeout_ms).map(convert_vec)).await
}

#[frb]
pub async fn test_proxy_latency(
    server: String,
    port: u16,
    timeout_ms: u32,
) -> std::result::Result<LatencyTestResult, String> {
    run(move || {
        engine::api::test_proxy_latency(server, port, timeout_ms).map(LatencyTestResult::from)
    })
    .await
}

#[frb]
pub async fn test_outbound_latency(
    outbound_name: String,
    timeout_ms: u32,
) -> std::result::Result<LatencyTestResult, String> {
    run(move || {
        engine::api::test_outbound_latency(outbound_name, timeout_ms).map(LatencyTestResult::from)
    })
    .await
}

#[frb]
pub async fn test_tcp_connectivity(
    server: String,
    port: u16,
    timeout_ms: u32,
) -> std::result::Result<LatencyTestResult, String> {
    run(move || {
        engine::api::test_tcp_connectivity(server, port, timeout_ms).map(LatencyTestResult::from)
    })
    .await
}

#[frb]
pub async fn test_shadowsocks_latency(
    server: String,
    port: u16,
    password: String,
    cipher: String,
    timeout_ms: u32,
) -> std::result::Result<LatencyTestResult, String> {
    run(move || {
        engine::api::test_shadowsocks_latency(server, port, password, cipher, timeout_ms)
            .map(LatencyTestResult::from)
    })
    .await
}

#[frb]
pub async fn test_proxies_latency(
    proxies: Vec<(String, u16)>,
    timeout_ms: u32,
) -> std::result::Result<Vec<LatencyTestResult>, String> {
    run(move || engine::api::test_proxies_latency(proxies, timeout_ms).map(convert_vec)).await
}

// ============== Traffic & connections ==============

#[frb]
pub async fn get_traffic_stats() -> std::result::Result<TrafficStats, String> {
    run(|| engine::api::get_traffic_stats().map(TrafficStats::from)).await
}

#[frb]
pub async fn get_traffic_stats_dto() -> std::result::Result<TrafficStatsDto, String> {
    run(|| {
        engine::api::get_traffic_stats_dto().map(|value| {
            let mut stats = TrafficStatsDto::from(value);
            stats.connection_count = engine::engine::global_tracker().active_count() as u32;
            stats
        })
    })
    .await
}

/// Active connections as the UI's connection list.
///
/// Convert the same active tracker rows used by the dashboard counters.
#[frb]
pub async fn get_connections() -> std::result::Result<Vec<ConnectionInfo>, String> {
    run(|| engine::api::get_active_connections().map(convert_vec)).await
}

#[frb]
pub async fn get_connections_dto() -> std::result::Result<Vec<ConnectionDto>, String> {
    run(|| engine::api::get_connections_dto().map(convert_vec)).await
}

#[frb]
pub async fn get_active_connections() -> std::result::Result<Vec<ActiveConnection>, String> {
    run(|| engine::api::get_active_connections().map(convert_vec)).await
}

#[frb]
pub async fn close_connection(connection_id: String) -> std::result::Result<(), String> {
    run(move || engine::api::close_connection_by_id(connection_id)).await
}

#[frb]
pub async fn close_connection_by_id(id: String) -> std::result::Result<(), String> {
    run(move || engine::api::close_connection_by_id(id)).await
}

#[frb]
pub async fn close_active_connection(connection_id: String) -> std::result::Result<bool, String> {
    run(move || engine::api::close_active_connection(connection_id)).await
}

#[frb]
pub async fn close_all_connections() -> std::result::Result<(), String> {
    run(|| engine::api::close_all_connections()).await
}

#[frb]
pub async fn close_all_connections_dto() -> std::result::Result<(), String> {
    run(|| engine::api::close_all_connections_dto()).await
}

/// Counters as `(total_count, total_upload, total_download, active_count)`.
#[frb]
pub async fn get_connection_stats() -> std::result::Result<(u64, u64, u64, u64), String> {
    run(|| engine::api::get_connection_stats()).await
}

// ============== Rules & DNS ==============

#[frb]
pub async fn get_rules() -> std::result::Result<Vec<RuleDto>, String> {
    run(|| engine::api::get_rules().map(convert_vec)).await
}

/// A window over the engine's rule table.
///
/// The whole-table call above sends every rule in one message, decoded on the
/// UI isolate; a profile with an inline ACL list makes that a multi-second
/// stall on the screen that asked for a diagnostic. A screen buys nothing
/// from rows it is not showing, so it asks for windows instead and the
/// bridge keeps the snapshot — see `rule_index` for the details of when it is
/// re-read.
#[frb]
pub async fn get_rules_window(
    offset: u32,
    limit: u32,
    refresh: bool,
) -> std::result::Result<RuleWindowDto, String> {
    run(move || crate::rule_index::window(offset, limit, refresh)).await
}

/// Case-insensitive substring search over rule type, payload and outbound.
///
/// The scan runs against the bridge's snapshot, so only matches cross the
/// boundary. `limit` bounds the returned list; `matched` still reports how
/// many rules matched in total, so the screen can say when it is showing a
/// subset.
#[frb]
pub async fn search_rules(
    needle: String,
    limit: u32,
) -> std::result::Result<RuleSearchResultDto, String> {
    run(move || crate::rule_index::search(&needle, limit)).await
}

#[frb]
pub async fn get_dns_config() -> std::result::Result<DnsConfigDto, String> {
    run(|| engine::api::get_dns_config().map(DnsConfigDto::from)).await
}

/// Start ArcadiaPlus's recursive resolver front-end (RecurseX).
///
/// `listen` is a `host:port` pair; port `0` asks the OS for a free port
/// and the bound address is returned. Queries are answered by iterative
/// resolution from the root — no upstream forwarder is involved.
///
/// `cachePath` turns on the persistent L3 cache: the resolver loads that
/// file when it starts and snapshots to it on an interval, so a restart
/// resumes with the answers the previous run had already learned instead of
/// walking from the roots again. Pass `null` (or an empty string) to keep
/// the cache in memory only.
///
/// Calling this while an instance is already running returns the existing
/// address instead of rebinding.
#[frb]
pub async fn start_recursive_dns(
    listen: String,
    cache_path: Option<String>,
) -> std::result::Result<String, String> {
    run(move || {
        let bound = recursive_dns::start(&listen, cache_path.as_deref())?;
        #[cfg(any(target_os = "android", test))]
        crate::vpn_resume::recursion(bound.clone(), cache_path);
        Ok::<String, String>(bound)
    })
    .await
}

/// Stop the recursive resolver front-end.
#[frb]
pub async fn stop_recursive_dns() -> std::result::Result<(), String> {
    run(|| {
        recursive_dns::stop()?;
        #[cfg(any(target_os = "android", test))]
        crate::vpn_resume::clear_recursion();
        Ok::<(), String>(())
    })
    .await
}

#[frb]
pub async fn get_recursive_dns_status() -> std::result::Result<RecursiveDnsStatus, String> {
    run(|| Ok::<RecursiveDnsStatus, String>(recursive_dns::status())).await
}

/// Bounded completed resolver calls, independent of the engine log level.
#[frb]
pub async fn get_dns_query_events() -> std::result::Result<DnsQuerySnapshot, String> {
    run(|| Ok::<_, String>(DnsQuerySnapshot::from(recurse_x::observation::snapshot()))).await
}

/// Clear in-memory query history without touching DNS caches or active traffic.
#[frb]
pub async fn clear_dns_query_events() -> std::result::Result<(), String> {
    run(|| {
        recurse_x::observation::configure(256);
        Ok::<_, String>(())
    })
    .await
}

// ============== Logs & diagnostics ==============

#[frb]
pub async fn get_logs(lines: Option<u32>) -> std::result::Result<Vec<String>, String> {
    run(move || engine::api::get_logs(lines)).await
}

#[frb]
pub async fn clear_logs() -> std::result::Result<(), String> {
    run(|| engine::api::clear_logs()).await
}

#[frb]
pub async fn set_log_level(level: String) -> std::result::Result<(), String> {
    let parsed = crate::logging::parse_level(&level)?;
    run(move || crate::logging::set_level(parsed)).await
}

#[frb]
pub async fn get_system_info() -> std::result::Result<SystemInfo, String> {
    run(|| engine::api::get_system_info().map(SystemInfo::from)).await
}

#[frb]
pub async fn get_version() -> String {
    run(|| Ok::<String, String>(engine::api::get_version()))
        .await
        .unwrap_or_default()
}

#[frb]
pub async fn get_build_info() -> String {
    run(|| Ok::<String, String>(engine::api::get_build_info()))
        .await
        .unwrap_or_default()
}

// ============== Control plane ==============

/// Start the loopback JSON-RPC server on `port`.
///
/// The token keeps corduit's `Option` shape, but `None` is almost never what
/// you want: corduit then generates a random token and never hands it back —
/// [`get_rpc_server_status`] reports only *that* one is required, never which
/// — so the server that comes up is one nobody, this app included, can
/// authenticate to. Pass a token you can actually show.
#[frb]
pub async fn start_rpc_server(port: u16, token: Option<String>) -> std::result::Result<(), String> {
    run(move || engine::api::start_rpc_server(port, token)).await
}

#[frb]
pub async fn stop_rpc_server() -> std::result::Result<(), String> {
    run(|| engine::api::stop_rpc_server()).await
}

#[frb]
pub async fn get_rpc_server_status() -> std::result::Result<RpcServerStatus, String> {
    run(|| engine::api::get_rpc_server_status().map(RpcServerStatus::from)).await
}

/// Start the Clash-compatible dashboard API at `external_controller`.
///
/// [`start_corduit`] already does this from `general.external-controller` and
/// `general.secret`, so this is for the case where the address changed after
/// the engine came up: a config reload does not rebind the controller, and
/// this is the only way to move it without stopping the proxy.
#[frb]
pub async fn start_external_controller(
    external_controller: String,
    secret: Option<String>,
) -> std::result::Result<(), String> {
    run(move || engine::api::start_external_controller(&external_controller, secret)).await
}

/// Start the dashboard API from the running config, if it declares one.
///
/// A config without `general.external-controller` is not an error here: the
/// engine reports success and leaves the controller off.
#[frb]
pub async fn start_external_controller_from_config() -> std::result::Result<(), String> {
    run(|| engine::api::start_external_controller_from_config()).await
}

#[frb]
pub async fn stop_external_controller() -> std::result::Result<(), String> {
    run(|| engine::api::stop_external_controller()).await
}

#[frb]
pub async fn get_external_controller_status()
-> std::result::Result<ExternalControllerStatus, String> {
    run(|| engine::api::get_external_controller_status().map(ExternalControllerStatus::from)).await
}

/// The engine's live `general` settings.
///
/// Read from the running instance rather than from the config the app holds,
/// which is the whole point: a mode switched through the dashboard API is
/// invisible to anything but this call.
#[frb]
pub async fn get_general_snapshot() -> std::result::Result<GeneralSnapshot, String> {
    run(|| engine::api::get_general_snapshot().map(GeneralSnapshot::from)).await
}

// ============== TUN ==============

#[frb]
pub async fn start_tun_mode(
    tun_name: String,
    tun_address: String,
    tun_netmask: String,
) -> std::result::Result<(), String> {
    run(move || engine::api::start_tun_mode(tun_name, tun_address, tun_netmask)).await
}

#[frb]
pub async fn stop_tun_mode() -> std::result::Result<(), String> {
    run(engine::api::stop_tun_mode).await
}

#[frb]
pub async fn enable_tun_mode() -> std::result::Result<TunStatus, String> {
    run(|| mode_operation(engine::api::enable_tun_mode).map(TunStatus::from)).await
}

#[frb]
pub async fn enable_tun_mode_with_mode(mode: String) -> std::result::Result<TunStatus, String> {
    run(move || {
        mode_operation(|| engine::api::enable_tun_mode_with_mode(mode)).map(TunStatus::from)
    })
    .await
}

#[frb]
pub async fn disable_tun_mode() -> std::result::Result<TunStatus, String> {
    run(|| engine::api::disable_tun_mode().map(TunStatus::from)).await
}

#[frb]
pub async fn get_tun_status() -> std::result::Result<TunStatus, String> {
    run(|| engine::api::get_tun_status().map(TunStatus::from)).await
}

#[frb]
pub async fn set_vpn_fd(fd: i32) {
    let _ = run(move || {
        engine::api::set_vpn_fd(fd);
        Ok::<(), String>(())
    })
    .await;
}

#[frb]
pub async fn clear_vpn_fd() {
    let _ = run(|| {
        engine::api::clear_vpn_fd();
        Ok::<(), String>(())
    })
    .await;
}

#[frb]
pub async fn set_protect_socket_callback_enabled(enabled: bool) {
    let _ = run(move || {
        engine::api::set_protect_socket_callback_enabled(enabled);
        Ok::<(), String>(())
    })
    .await;
}

#[frb]
pub async fn is_wintun_available() -> bool {
    run(|| Ok::<bool, String>(engine::api::is_wintun_available()))
        .await
        .unwrap_or(false)
}

#[frb]
pub async fn get_wintun_dll_path() -> Option<String> {
    run(|| Ok::<Option<String>, String>(engine::api::get_wintun_dll_path()))
        .await
        .unwrap_or(None)
}

#[frb]
pub async fn ensure_wintun_dll() -> std::result::Result<String, String> {
    run(|| engine::api::ensure_wintun_dll()).await
}

#[frb]
pub async fn list_uwp_loopback() -> std::result::Result<Vec<UwpLoopbackEntry>, String> {
    run(|| {
        engine::api::list_uwp_loopback()
            .map(|entries| entries.into_iter().map(UwpLoopbackEntry::from).collect())
    })
    .await
}

#[frb]
pub async fn set_uwp_loopback(family: String, exempt: bool) -> std::result::Result<(), String> {
    run(move || engine::api::set_uwp_loopback(&family, exempt)).await
}

// ============== Platform proxy mode ==============

#[frb]
pub async fn set_windows_proxy_mode(mode: String) -> std::result::Result<bool, String> {
    run(move || mode_operation(|| engine::api::set_windows_proxy_mode(mode))).await
}

#[frb]
pub async fn get_windows_proxy_mode_str() -> String {
    run(|| Ok::<String, String>(engine::api::get_windows_proxy_mode_str()))
        .await
        .unwrap_or_default()
}

/// Windows TUN counters as `(packets_received, packets_sent, bytes_received,
/// bytes_sent, tcp_connections, udp_sessions)`.
#[frb]
pub async fn get_windows_tun_stats() -> std::result::Result<(u64, u64, u64, u64, u64, u64), String>
{
    run(|| {
        engine::api::get_windows_tun_stats().map(
            |(packets_received, packets_sent, bytes_received, bytes_sent, tcp, udp)| {
                (
                    packets_received,
                    packets_sent,
                    bytes_received,
                    bytes_sent,
                    tcp as u64,
                    udp as u64,
                )
            },
        )
    })
    .await
}

#[frb]
pub async fn set_android_vpn_fd(fd: i32) {
    let _ = run(move || {
        engine::api::set_android_vpn_fd(fd);
        Ok::<(), String>(())
    })
    .await;
}

#[frb]
pub async fn get_android_vpn_fd() -> i32 {
    run(|| Ok::<i32, String>(engine::api::get_android_vpn_fd()))
        .await
        .unwrap_or(-1)
}

#[frb]
pub async fn clear_android_vpn_fd() {
    let _ = run(|| {
        engine::api::clear_android_vpn_fd();
        Ok::<(), String>(())
    })
    .await;
}

#[frb]
pub async fn set_android_proxy_mode(mode: String) {
    let _ = run(move || {
        engine::api::set_android_proxy_mode(mode);
        #[cfg(any(target_os = "android", test))]
        crate::vpn_resume::changed();
        Ok::<(), String>(())
    })
    .await;
}

#[frb]
pub async fn get_android_proxy_mode() -> String {
    run(|| Ok::<String, String>(engine::api::get_android_proxy_mode()))
        .await
        .unwrap_or_default()
}

#[frb]
pub async fn start_android_vpn() -> std::result::Result<bool, String> {
    run(|| engine::api::start_android_vpn()).await
}

#[frb]
pub async fn stop_android_vpn() -> std::result::Result<bool, String> {
    run(|| engine::api::stop_android_vpn()).await
}
