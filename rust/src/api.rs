//! The FFI surface: one corduit call in, one async Dart future out.
//!
//! corduit's API is synchronous; Dart's FFI contract here is not. Every
//! entry point therefore funnels through [`run`], which moves the work to
//! a blocking worker thread so a `start_proxy` that takes a second, or a
//! latency probe that takes ten, can never stall the Flutter isolate or
//! the async executor.
//!
//! Diagnostic windows bound the amount of data copied across the bridge.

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

/// Return the local key pair as UTF-8 bytes so that Dart can erase its buffer.
/// A fixed method and fixed arguments keep this bridge independent of the
/// registry version and exclude arbitrary calls to the trusted dispatcher.
pub async fn generate_age_key(algorithm: String) -> std::result::Result<Vec<u8>, String> {
    run(move || {
        let args = match algorithm.as_str() {
            "X25519" => c"{\"algorithm\":\"X25519\"}",
            "MLKEM768-X25519" | "MLKEY768-X25519" => c"{\"algorithm\":\"MLKEM768-X25519\"}",
            "ED25519" => c"{\"algorithm\":\"ED25519\"}",
            _ => return Err("Unsupported age algorithm"),
        };
        if !engine::rpc::CORDUIT_METHODS.contains(&"generate_age_key") {
            return Err("Age key generation requires Corduit 0.5.0 or later");
        }
        // SAFETY: static C strings are valid for the call. The return buffer
        // is owned until the matching free, and its contents are never logged.
        unsafe {
            let response = engine::ffi::corduit_call(c"generate_age_key".as_ptr(), args.as_ptr());
            let bytes = (response.code == 0 && !response.data.is_null())
                .then(|| std::ffi::CStr::from_ptr(response.data).to_bytes().to_vec());
            engine::ffi::corduit_string_free(response.data);
            bytes.ok_or("Could not generate an age key")
        }
    })
    .await
}

/// Preview Quantumult X metadata locally. Only the text input is exposed so
/// an untrusted install link cannot initiate a download or open a local file.
pub async fn preview_qx_resources(source: String) -> std::result::Result<String, String> {
    run(move || {
        if !engine::rpc::CORDUIT_METHODS.contains(&"profile_catalog") {
            return Err("Quantumult X catalogs require Corduit 0.5.0 or later");
        }
        const INVALID: &str = "Invalid Quantumult X catalog";
        if source.len() > 2 << 20 || source.contains('\0') {
            return Err(INVALID);
        }
        let input = nextjson::json!({"text":source,"qx_options":true});
        let args = std::ffi::CString::new(nextjson::to_string(&input).map_err(|_| INVALID)?)
            .map_err(|_| INVALID)?;
        // SAFETY: args lives through the call. Copy valid UTF-8 before freeing
        // the library's allocation. Parser diagnostics can contain private URLs.
        unsafe {
            let response = engine::ffi::corduit_call(c"profile_catalog".as_ptr(), args.as_ptr());
            let result = if response.code == 0 && !response.data.is_null() {
                std::ffi::CStr::from_ptr(response.data)
                    .to_str()
                    .map(str::to_owned)
                    .map_err(|_| INVALID)
            } else {
                Err(INVALID)
            };
            engine::ffi::corduit_string_free(response.data);
            result
        }
    })
    .await
}

/// `calivene` entry point: installs tracing and panic capture once.
///
/// The subscriber is installed here rather than through `corduit::api::init_app`
/// because corduit's installer runs once per process and cannot change the
/// level afterwards — see [`crate::logging`]. Process environment variables are
/// left alone: backtrace capture uses the environment the app started with, and
/// mutating it after worker threads exist is a data race dressed as
/// configuration.
#[cfg_attr(calivene_expand, allow(reason = "calivene: init"))]
pub fn init_app() {
    recurse_x::observation::configure(256);
    let _ = crate::logging::init(crate::logging::LogFilter::UpTo(tracing::Level::INFO));
    static PANIC_CAPTURE: std::sync::Once = std::sync::Once::new();
    PANIC_CAPTURE.call_once(calivene::PanicBacktrace::setup);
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
pub async fn validate_mrs(bytes: Vec<u8>, behavior: String) -> Result<u32, String> {
    run(move || crate::binary_rules::count_mrs(&bytes, &behavior)).await
}

/// Validate an intact sing-box binary provider before cache publication.
/// Classical counts top-level rules. Typed sets count encoded keys or ranges.
pub async fn validate_srs(bytes: Vec<u8>, behavior: String) -> Result<u32, String> {
    run(move || crate::binary_rules::count_srs(&bytes, &behavior)).await
}

/// Read the bounded staging file on the native worker, avoiding a Dart payload
/// and a second copy in the FFI request.
pub async fn validate_binary_rules_file(
    path: String,
    behavior: String,
    srs: bool,
) -> Result<u32, String> {
    run(move || crate::binary_rules::from_file(std::path::Path::new(&path), &behavior, srs)).await
}

/// Live Rust allocations in this process, excluding native stacks and mappings.
#[cfg_attr(calivene_expand, allow(reason = "calivene: sync"))]
pub fn core_heap_bytes() -> u64 {
    crate::memory::allocated_bytes()
}

/// The linked Corduit release includes bounded WebAssembly transforms.
#[cfg_attr(calivene_expand, allow(reason = "calivene: sync"))]
pub fn profile_scripts_available() -> bool {
    true
}

/// Run a separately selected local policy. Return validated JSON without
/// changing the current profile, listener state or selector registry.
pub async fn transform_profile(
    module: Vec<u8>,
    source: String,
) -> std::result::Result<String, String> {
    static TRANSFORM: tokio::sync::Semaphore = tokio::sync::Semaphore::const_new(1);
    let permit = TRANSFORM
        .try_acquire()
        .map_err(|_| "A profile transformation is already running".to_string())?;
    run(move || {
        // Keep the permit if the caller drops its future while the blocking
        // worker is still using the interpreter's memory and CPU budget.
        let _permit = permit;
        let script = engine::engine::script::ProfileScript::compile(&module)?;
        drop(module);
        script.apply_json(&source)
    })
    .await
}

/// Validate a config without starting anything.
pub async fn test_config(config_json: String) -> std::result::Result<bool, String> {
    run(move || crate::engine_profile::test(config_json)).await
}

/// Build the engine from a JSON config. Does not start listeners.
pub async fn initialize_corduit(config_json: String) -> std::result::Result<(), String> {
    run(move || {
        #[cfg(any(target_os = "android", test))]
        let resume_config = config_json.clone();
        crate::engine_profile::change(|| {
            crate::engine_profile::initialize(config_json)?;
            #[cfg(any(target_os = "android", test))]
            crate::vpn_resume::configuration(resume_config);
            Ok::<(), engine::CorduitError>(())
        })
    })
    .await
}

/// Start listeners, outbounds and the DNS server.
pub async fn start_corduit() -> std::result::Result<(), String> {
    run(crate::engine_profile::start).await
}

/// Stop the engine and release every listener it owns.
pub async fn stop_corduit() -> std::result::Result<(), String> {
    run(|| crate::engine_profile::change(engine::api::stop_corduit)).await
}

/// Replace the running config.
pub async fn reload_corduit(config_json: String) -> std::result::Result<(), String> {
    run(move || {
        #[cfg(any(target_os = "android", test))]
        let resume_config = config_json.clone();
        crate::engine_profile::change(|| {
            #[cfg(target_os = "android")]
            crate::android_dns::check_reload(&config_json)?;
            crate::engine_profile::reload(config_json)?;
            #[cfg(any(target_os = "android", test))]
            crate::vpn_resume::configuration(resume_config);
            Ok::<(), engine::CorduitError>(())
        })
    })
    .await
}

/// Engine status snapshot.
pub async fn get_corduit_status() -> std::result::Result<ProxyStatus, String> {
    run(|| engine::api::get_corduit_status().map(ProxyStatus::from)).await
}

// ============== Proxy control ==============

/// Start the engine straight from a config document.
///
/// Corduit accepts native and Clash-shaped JSON or YAML here.
pub async fn start_proxy_from_yaml(yaml_config: String) -> std::result::Result<(), String> {
    run(move || crate::engine_profile::change(|| engine::api::start_proxy_from_yaml(yaml_config)))
        .await
}

/// Start the engine from a Corduit profile file.
pub async fn start_proxy_from_file(config_path: String) -> std::result::Result<(), String> {
    run(move || crate::engine_profile::change(|| engine::api::start_proxy_from_file(config_path)))
        .await
}

pub async fn stop_proxy() -> std::result::Result<(), String> {
    stop_corduit().await
}

pub async fn is_proxy_running() -> std::result::Result<bool, String> {
    run(engine::api::is_proxy_running).await
}

/// Replace the running config from a native or Clash-shaped profile.
pub async fn reload_config_from_yaml(yaml_config: String) -> std::result::Result<(), String> {
    run(move || crate::engine_profile::change(|| engine::api::reload_config_from_yaml(yaml_config)))
        .await
}

/// Replace the running config from a Corduit profile file.
pub async fn reload_config_from_file(config_path: String) -> std::result::Result<(), String> {
    run(move || crate::engine_profile::change(|| engine::api::reload_config_from_file(config_path)))
        .await
}

pub async fn set_proxy_mode(mode: i32) -> std::result::Result<(), String> {
    run(move || {
        mode_operation(|| engine::api::set_proxy_mode(mode))?;
        #[cfg(any(target_os = "android", test))]
        crate::vpn_resume::changed();
        Ok::<(), String>(())
    })
    .await
}

pub async fn get_proxy_mode() -> std::result::Result<i32, String> {
    run(engine::api::get_proxy_mode).await
}

// ============== Proxies & groups ==============

pub async fn get_proxies() -> std::result::Result<Vec<ProxyInfoDto>, String> {
    run(|| engine::api::get_proxies().map(convert_vec)).await
}

pub async fn get_proxy_groups() -> std::result::Result<Vec<ProxyGroupDto>, String> {
    run(|| engine::api::get_proxy_groups().map(convert_vec)).await
}

pub async fn select_proxy(group_tag: String, proxy_tag: String) -> std::result::Result<(), String> {
    run(move || {
        engine::api::select_proxy(group_tag, proxy_tag)?;
        #[cfg(any(target_os = "android", test))]
        crate::vpn_resume::changed();
        Ok::<(), String>(())
    })
    .await
}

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

pub async fn get_selected_proxy_in_group(
    group_name: String,
) -> std::result::Result<Option<String>, String> {
    run(move || engine::api::get_selected_proxy_in_group(group_name)).await
}

// ============== Latency probes ==============

pub async fn speed_proxy_tags() -> Result<Vec<String>, String> {
    run(engine::api::speed_proxy_tags).await
}

/// A per-run token lets Home stop a transfer without cancelling a later test.
#[cfg_attr(calivene_expand, allow(reason = "calivene: opaque"))]
#[derive(Default)]
pub struct SpeedProbe {
    cancel: engine::common::CancellationToken,
}

impl SpeedProbe {
    #[cfg_attr(calivene_expand, allow(reason = "calivene: sync"))]
    pub fn new() -> Self {
        Self::default()
    }

    /// A missing tag uses direct egress, even when a proxy is running.
    pub async fn measure(&self, tag: Option<String>) -> Result<SpeedMeasurement, String> {
        let cancel = self.cancel.clone();
        run(move || engine::api::measure_speed(tag.as_deref(), &cancel).map(Into::into)).await
    }

    #[cfg_attr(calivene_expand, allow(reason = "calivene: sync"))]
    pub fn cancel(&self) {
        self.cancel.cancel();
    }
}

/// Round-trip to `test_url` through the named outbound; returns millis.
pub async fn test_proxy_latency_dto(
    tag: String,
    test_url: String,
    timeout_ms: u64,
) -> std::result::Result<u64, String> {
    run(move || crate::engine_profile::latency(tag, test_url, timeout_ms)).await
}

pub async fn test_all_proxies_latency(
    test_url: String,
    timeout_ms: u64,
) -> std::result::Result<Vec<ProxyLatencyDto>, String> {
    run(move || engine::api::test_all_proxies_latency(test_url, timeout_ms).map(convert_vec)).await
}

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

pub async fn test_outbound_latency(
    outbound_name: String,
    timeout_ms: u32,
) -> std::result::Result<LatencyTestResult, String> {
    run(move || {
        engine::api::test_outbound_latency(outbound_name, timeout_ms).map(LatencyTestResult::from)
    })
    .await
}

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

pub async fn test_proxies_latency(
    proxies: Vec<(String, u16)>,
    timeout_ms: u32,
) -> std::result::Result<Vec<LatencyTestResult>, String> {
    run(move || engine::api::test_proxies_latency(proxies, timeout_ms).map(convert_vec)).await
}

// ============== Traffic & connections ==============

pub async fn get_traffic_stats() -> std::result::Result<TrafficStats, String> {
    run(|| engine::api::get_traffic_stats().map(TrafficStats::from)).await
}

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
pub async fn get_connections() -> std::result::Result<Vec<ConnectionInfo>, String> {
    run(|| engine::api::get_active_connections().map(convert_vec)).await
}

pub async fn get_connections_dto() -> std::result::Result<Vec<ConnectionDto>, String> {
    run(|| engine::api::get_connections_dto().map(convert_vec)).await
}

pub async fn get_active_connections() -> std::result::Result<Vec<ActiveConnection>, String> {
    run(|| engine::api::get_active_connections().map(convert_vec)).await
}

pub async fn get_connection_window(offset: u32) -> Result<ConnectionWindowDto, String> {
    run(move || Ok::<_, String>(crate::diagnostics::connections(offset))).await
}

pub async fn close_connection(connection_id: String) -> std::result::Result<(), String> {
    run(move || engine::api::close_connection_by_id(connection_id)).await
}

pub async fn close_connection_by_id(id: String) -> std::result::Result<(), String> {
    run(move || engine::api::close_connection_by_id(id)).await
}

pub async fn close_active_connection(connection_id: String) -> std::result::Result<bool, String> {
    run(move || engine::api::close_active_connection(connection_id)).await
}

pub async fn close_all_connections() -> std::result::Result<(), String> {
    run(engine::api::close_all_connections).await
}

pub async fn close_all_connections_dto() -> std::result::Result<(), String> {
    run(engine::api::close_all_connections_dto).await
}

/// Counters as `(total_count, total_upload, total_download, active_count)`.
pub async fn get_connection_stats() -> std::result::Result<(u64, u64, u64, u64), String> {
    run(engine::api::get_connection_stats).await
}

// ============== Rules & DNS ==============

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
pub async fn get_rules_window(
    offset: u32,
    limit: u32,
    refresh: bool,
) -> std::result::Result<RuleWindowDto, String> {
    run(move || crate::rule_index::window(offset, limit, refresh)).await
}

pub async fn get_rule_matches(
    needle: String,
    offset: u32,
    limit: u32,
    refresh: bool,
) -> std::result::Result<RuleWindowDto, String> {
    run(move || crate::rule_index::search_window(&needle, offset, limit, refresh)).await
}

/// Case-insensitive substring search over rule type, payload and outbound.
///
/// The scan runs against the bridge's snapshot, so only matches cross the
/// boundary. `limit` bounds the returned list; `matched` still reports how
/// many rules matched in total, so the screen can say when it is showing a
/// subset.
pub async fn search_rules(
    needle: String,
    limit: u32,
) -> std::result::Result<RuleSearchResultDto, String> {
    run(move || crate::rule_index::search(&needle, limit)).await
}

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
pub async fn stop_recursive_dns() -> std::result::Result<(), String> {
    run(|| {
        recursive_dns::stop()?;
        #[cfg(any(target_os = "android", test))]
        crate::vpn_resume::clear_recursion();
        Ok::<(), String>(())
    })
    .await
}

pub async fn get_recursive_dns_status() -> std::result::Result<RecursiveDnsStatus, String> {
    run(|| Ok::<RecursiveDnsStatus, String>(recursive_dns::status())).await
}

/// Filter the latest resolver calls before transferring the requested page.
pub async fn get_dns_query_window(
    offset: u32,
    query: String,
    filter: String,
) -> Result<DnsQuerySnapshot, String> {
    run(move || {
        crate::diagnostics::dns(recurse_x::observation::snapshot(), offset, &query, &filter)
    })
    .await
}

/// Clear in-memory query history without touching DNS caches or active traffic.
pub async fn clear_dns_query_events() -> std::result::Result<(), String> {
    run(|| {
        recurse_x::observation::configure(256);
        Ok::<_, String>(())
    })
    .await
}

// ============== Logs & diagnostics ==============

pub async fn get_logs(lines: Option<u32>) -> std::result::Result<Vec<String>, String> {
    run(move || engine::api::get_logs(lines)).await
}

pub async fn get_log_window(
    offset: u32,
    level: String,
    diagnostics: Vec<String>,
) -> Result<LogWindowDto, String> {
    run(move || {
        let logs = engine::api::get_logs(Some(1000)).map_err(|e| e.to_string())?;
        crate::diagnostics::logs(logs, diagnostics, offset, &level)
    })
    .await
}

pub async fn clear_logs() -> std::result::Result<(), String> {
    run(engine::api::clear_logs).await
}

pub async fn set_log_level(level: String) -> std::result::Result<(), String> {
    let parsed = crate::logging::parse_level(&level)?;
    run(move || crate::logging::set_level(parsed)).await
}

pub async fn get_system_info() -> std::result::Result<SystemInfo, String> {
    run(|| engine::api::get_system_info().map(SystemInfo::from)).await
}

pub async fn get_version() -> String {
    run(|| Ok::<String, String>(engine::api::get_version()))
        .await
        .unwrap_or_default()
}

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
pub async fn start_rpc_server(port: u16, token: Option<String>) -> std::result::Result<(), String> {
    run(move || engine::api::start_rpc_server(port, token)).await
}

pub async fn stop_rpc_server() -> std::result::Result<(), String> {
    run(engine::api::stop_rpc_server).await
}

pub async fn get_rpc_server_status() -> std::result::Result<RpcServerStatus, String> {
    run(|| engine::api::get_rpc_server_status().map(RpcServerStatus::from)).await
}

/// Start the Clash-compatible dashboard API at `external_controller`.
///
/// [`start_corduit`] already does this from `general.external-controller` and
/// `general.secret`, so this is for the case where the address changed after
/// the engine came up: a config reload does not rebind the controller, and
/// this is the only way to move it without stopping the proxy.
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
pub async fn start_external_controller_from_config() -> std::result::Result<(), String> {
    run(engine::api::start_external_controller_from_config).await
}

pub async fn stop_external_controller() -> std::result::Result<(), String> {
    run(engine::api::stop_external_controller).await
}

pub async fn get_external_controller_status()
-> std::result::Result<ExternalControllerStatus, String> {
    run(|| engine::api::get_external_controller_status().map(ExternalControllerStatus::from)).await
}

/// The engine's live `general` settings.
///
/// Read from the running instance rather than from the config the app holds,
/// which is the whole point: a mode switched through the dashboard API is
/// invisible to anything but this call.
pub async fn get_general_snapshot() -> std::result::Result<GeneralSnapshot, String> {
    run(|| engine::api::get_general_snapshot().map(GeneralSnapshot::from)).await
}

// ============== TUN ==============

pub async fn start_tun_mode(
    tun_name: String,
    tun_address: String,
    tun_netmask: String,
) -> std::result::Result<(), String> {
    run(move || engine::api::start_tun_mode(tun_name, tun_address, tun_netmask)).await
}

pub async fn stop_tun_mode() -> std::result::Result<(), String> {
    run(engine::api::stop_tun_mode).await
}

pub async fn enable_tun_mode() -> std::result::Result<TunStatus, String> {
    run(|| mode_operation(engine::api::enable_tun_mode).map(TunStatus::from)).await
}

pub async fn enable_tun_mode_with_mode(mode: String) -> std::result::Result<TunStatus, String> {
    run(move || {
        mode_operation(|| engine::api::enable_tun_mode_with_mode(mode)).map(TunStatus::from)
    })
    .await
}

pub async fn disable_tun_mode() -> std::result::Result<TunStatus, String> {
    run(|| engine::api::disable_tun_mode().map(TunStatus::from)).await
}

pub async fn get_tun_status() -> std::result::Result<TunStatus, String> {
    run(|| engine::api::get_tun_status().map(TunStatus::from)).await
}

pub async fn set_vpn_fd(fd: i32) {
    let _ = run(move || {
        engine::api::set_vpn_fd(fd);
        Ok::<(), String>(())
    })
    .await;
}

pub async fn clear_vpn_fd() {
    let _ = run(|| {
        engine::api::clear_vpn_fd();
        Ok::<(), String>(())
    })
    .await;
}

pub async fn set_protect_socket_callback_enabled(enabled: bool) {
    let _ = run(move || {
        engine::api::set_protect_socket_callback_enabled(enabled);
        Ok::<(), String>(())
    })
    .await;
}

pub async fn is_wintun_available() -> bool {
    run(|| Ok::<bool, String>(engine::api::is_wintun_available()))
        .await
        .unwrap_or(false)
}

pub async fn list_uwp_loopback() -> std::result::Result<Vec<UwpLoopbackEntry>, String> {
    run(|| {
        engine::api::list_uwp_loopback()
            .map(|entries| entries.into_iter().map(UwpLoopbackEntry::from).collect())
    })
    .await
}

pub async fn set_uwp_loopback(family: String, exempt: bool) -> std::result::Result<(), String> {
    run(move || engine::api::set_uwp_loopback(&family, exempt)).await
}

// ============== Platform proxy mode ==============

pub async fn set_windows_proxy_mode(mode: String) -> std::result::Result<bool, String> {
    run(move || mode_operation(|| engine::api::set_windows_proxy_mode(mode))).await
}

pub async fn get_windows_proxy_mode_str() -> String {
    run(|| Ok::<String, String>(engine::api::get_windows_proxy_mode_str()))
        .await
        .unwrap_or_default()
}

/// Windows TUN counters as `(packets_received, packets_sent, bytes_received,
/// bytes_sent, tcp_connections, udp_sessions)`.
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

pub async fn set_android_vpn_fd(fd: i32) {
    let _ = run(move || {
        engine::api::set_android_vpn_fd(fd);
        Ok::<(), String>(())
    })
    .await;
}

pub async fn get_android_vpn_fd() -> i32 {
    run(|| Ok::<i32, String>(engine::api::get_android_vpn_fd()))
        .await
        .unwrap_or(-1)
}

pub async fn clear_android_vpn_fd() {
    let _ = run(|| {
        engine::api::clear_android_vpn_fd();
        Ok::<(), String>(())
    })
    .await;
}

pub async fn set_android_proxy_mode(mode: String) {
    let _ = run(move || {
        engine::api::set_android_proxy_mode(mode);
        #[cfg(any(target_os = "android", test))]
        crate::vpn_resume::changed();
        Ok::<(), String>(())
    })
    .await;
}

pub async fn get_android_proxy_mode() -> String {
    run(|| Ok::<String, String>(engine::api::get_android_proxy_mode()))
        .await
        .unwrap_or_default()
}

pub async fn start_android_vpn() -> std::result::Result<bool, String> {
    run(engine::api::start_android_vpn).await
}

pub async fn stop_android_vpn() -> std::result::Result<bool, String> {
    run(engine::api::stop_android_vpn).await
}
