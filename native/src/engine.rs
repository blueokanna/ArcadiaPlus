use std::fs::{self, File};
use std::io::{Read, Write};
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, mpsc};

use crate::appearance::{LayoutPreferences, Preference};
use crate::diagnostics::{Job, Reading, Request};
use rust_lib_arcadiaplus as core;
use rust_lib_arcadiaplus::native::{Listener, LocalProfile, MAX_PROFILE_BYTES, download_profile};
use tokio::sync::mpsc as commands;

#[cfg(all(feature = "desktop", target_os = "linux"))]
mod gnome_proxy;
mod json;
#[cfg(all(feature = "desktop", target_os = "macos"))]
mod mac_proxy;
mod profiles;
pub(crate) mod qr;
#[cfg(feature = "desktop")]
mod tunnel;
#[cfg(all(feature = "desktop", target_os = "linux"))]
use gnome_proxy::GnomeProxy as UnixProxy;
#[cfg(all(feature = "desktop", target_os = "macos"))]
use mac_proxy::MacProxy as UnixProxy;
use profiles::Store;
pub use profiles::{Catalog, ProfileEntry};
#[cfg(feature = "desktop")]
pub use tunnel::Tunnel;

const PROFILE_FILE: &str = "active-profile";
const APPEARANCE_FILE: &str = "appearance";
const LAYOUT_FILE: &str = "layout.json";
const GEO_DATABASE: &[u8] = include_bytes!("../../assets/Country.mmdb");
const GEO_FILE: &str = "Country.mmdb";
const MAX_NAME_BYTES: usize = 256;
pub const RULE_PAGE: u32 = 100;

// Corduit owns a process-wide runtime. A replacement window may start while the
// previous worker is still closing its listeners.
static ENGINE: Mutex<()> = Mutex::new(());

#[derive(Clone)]
pub struct Profile {
    pub name: String,
    pub bytes: usize,
    pub listeners: Vec<Listener>,
    #[cfg(target_os = "android")]
    pub vpn_mtu: u16,
}

pub enum Source {
    Text(String, &'static str),
    #[cfg(feature = "desktop")]
    Path(PathBuf),
    #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
    File(File, String),
}

enum Import {
    Profile { text: String, name: String },
    Qr(QrCandidate),
}

pub struct QrCandidate {
    text: String,
    pub host: Option<String>,
}

impl QrCandidate {
    pub(crate) fn new(text: String) -> Result<Self, String> {
        if text.len() > qr::MAX_TEXT || text.trim().is_empty() || text.contains('\0') {
            return Err("The QR code does not contain a supported profile".into());
        }
        let host = text
            .trim()
            .split_once("://")
            .filter(|(scheme, _)| {
                ["http", "https"]
                    .iter()
                    .any(|value| scheme.eq_ignore_ascii_case(value))
            })
            .map(|_| profiles::subscription_name(text.trim()))
            .transpose()?;
        Ok(Self { text, host })
    }

    pub fn accept(self) -> Command {
        if self.host.is_some() {
            Command::ImportSubscription(self.text)
        } else {
            Command::Import(Source::Text(self.text, "QR code"))
        }
    }
}

impl Source {
    fn document(self) -> Result<Import, String> {
        let (file, name) = match self {
            Self::Text(text, name) => {
                if text.len() > MAX_PROFILE_BYTES {
                    return Err("The profile exceeds the size limit".into());
                }
                return Ok(Import::Profile {
                    text,
                    name: name.into(),
                });
            }
            #[cfg(feature = "desktop")]
            Self::Path(path) => {
                let name = path.file_name().map(|value| value.to_string_lossy());
                let name = file_name(name.as_deref().unwrap_or_default());
                let file = File::open(path).map_err(|_| "The profile could not be opened")?;
                (file, name)
            }
            #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
            Self::File(file, name) => (file, file_name(&name)),
        };
        let bytes = read_bytes(file, MAX_PROFILE_BYTES)?;
        if let Some(format) = qr::format(&bytes) {
            return QrCandidate::new(qr::decode(&bytes, format)?).map(Import::Qr);
        }
        let text = String::from_utf8(bytes).map_err(|_| "The profile must be UTF-8 text")?;
        Ok(Import::Profile { text, name })
    }
}

fn file_name(source: &str) -> String {
    let mut name = String::new();
    for c in source.trim().chars().filter(|c| {
        !c.is_control() && !matches!(c, '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
    }) {
        if name.len() + c.len_utf8() > MAX_NAME_BYTES {
            break;
        }
        name.push(c);
    }
    if name.is_empty() {
        return "Profile".into();
    }
    name
}

struct ActiveProfile {
    info: Profile,
    engine: LocalProfile,
}

impl ActiveProfile {
    fn parse(name: String, document: &str) -> Result<Self, String> {
        let engine = LocalProfile::parse(document)?;
        Ok(Self {
            info: Profile {
                name,
                bytes: document.len(),
                listeners: engine.listeners().to_vec(),
                #[cfg(target_os = "android")]
                vpn_mtu: engine.vpn_mtu(),
            },
            engine,
        })
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, nextjson::NsonSerialize, nextjson::NsonDeserialize)]
#[nextjson(rename_all = "snake_case")]
pub enum Query {
    Overview,
    Groups,
    Connections(u32),
    Rules(u32),
    Logs(u32),
    Dns(u32),
}

pub enum Detail {
    Overview,
    Groups(Vec<core::ProxyGroupDto>),
    Connections(core::ConnectionWindowDto),
    Rules(core::RuleWindowDto),
    Logs(core::LogWindowDto),
    Dns(core::DnsQuerySnapshot),
}

pub struct Snapshot {
    pub traffic: Option<core::native::Traffic>,
    pub mode: Option<i32>,
    #[cfg(feature = "desktop")]
    pub tunnel: Option<Tunnel>,
    #[cfg(feature = "desktop")]
    pub system_proxy: Option<bool>,
    pub detail: Result<Detail, String>,
}

pub enum Command {
    Import(Source),
    ImportSubscription(String),
    RefreshProfile(u64),
    SetSubscriptionAutoRefresh(u64, bool),
    ActivateProfile(u64),
    RemoveProfile(u64),
    Start,
    Stop,
    Mode(i32),
    Select {
        group: String,
        member: String,
    },
    Probe {
        group: String,
        member: String,
    },
    Close(String),
    CloseAll,
    ClearDns,
    Diagnose(Request),
    CancelDiagnostic,
    #[cfg(feature = "desktop")]
    SystemProxy(bool),
    #[cfg(feature = "desktop")]
    Tunnel(bool),
    Appearance(Preference),
    Layout(LayoutPreferences),
    ProxyOptions(core::native::LocalOptions),
    Read(Query),
}

pub enum Reply {
    LoadedAppearance(Preference),
    LoadedLayout(LayoutPreferences),
    LoadedProxyOptions(core::native::LocalOptions),
    Status(Result<Catalog, String>),
    ScannedQr(QrCandidate),
    Refreshed(Catalog),
    Changed {
        result: Result<(), String>,
        running: bool,
    },
    Snapshot(Query, Snapshot),
    Probed {
        group: String,
        member: String,
        latency_ms: Option<u64>,
    },
    Appearance(Result<Preference, String>),
    Layout(Result<LayoutPreferences, String>),
    ProxyOptions(Result<core::native::LocalOptions, String>),
    Diagnostic(Result<Box<Reading>, String>),
}

pub struct Client {
    pub commands: commands::Sender<Command>,
    pub replies: mpsc::Receiver<Reply>,
    #[cfg(feature = "desktop")]
    worker: std::thread::JoinHandle<()>,
}

impl Client {
    pub fn open(directory: PathBuf, wake: Arc<dyn Fn() + Send + Sync>) -> std::io::Result<Self> {
        let (commands, incoming) = commands::channel(4);
        let (outgoing, replies) = mpsc::channel();
        let worker = std::thread::Builder::new()
            .name("arcadia-engine".into())
            .spawn(move || {
                serve(directory, incoming, move |reply| {
                    if outgoing.send(reply).is_ok() {
                        wake();
                    }
                });
            })?;
        #[cfg(not(feature = "desktop"))]
        drop(worker);
        Ok(Self {
            commands,
            replies,
            #[cfg(feature = "desktop")]
            worker,
        })
    }

    #[cfg(feature = "desktop")]
    pub fn shutdown(self) {
        drop(self.commands);
        drop(self.replies);
        if self.worker.join().is_err() {
            log::error!("The engine worker panicked during shutdown");
        }
    }
}

fn serve(
    directory: PathBuf,
    mut incoming: commands::Receiver<Command>,
    send: impl Fn(Reply) + Clone + Send + 'static,
) {
    let _lease = ENGINE
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    let runtime = match tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
    {
        Ok(runtime) => runtime,
        Err(_) => {
            send(Reply::Status(Err(
                "The engine worker could not start".into()
            )));
            return;
        }
    };
    core::init_app();
    let appearance = match fs::read(directory.join(APPEARANCE_FILE)).as_deref() {
        Ok(b"light") => Preference::Light,
        Ok(b"dark") => Preference::Dark,
        _ => Preference::System,
    };
    send(Reply::LoadedAppearance(appearance));
    let layout = load_layout(&directory);
    if let Some(layout) = layout {
        send(Reply::LoadedLayout(layout));
    }
    const PROXY_OPTIONS_FILE: &str = "proxy-options.json";
    let mut proxy_options = File::open(directory.join(PROXY_OPTIONS_FILE))
        .ok()
        .and_then(|file| nextjson::from_reader(json::Io(file)).ok())
        .unwrap_or_default();
    send(Reply::LoadedProxyOptions(proxy_options));
    let mut profiles = match Store::open(&directory) {
        Ok(store) => {
            send(Reply::Status(Ok(store.catalog())));
            Some(store)
        }
        Err(error) => {
            send(Reply::Status(Err(error)));
            None
        }
    };
    #[cfg(all(feature = "desktop", any(target_os = "linux", target_os = "macos")))]
    let mut unix_proxy = UnixProxy::new(&directory, profiles.is_some());
    #[cfg(all(feature = "desktop", any(target_os = "linux", target_os = "macos")))]
    if let Err(error) = unix_proxy.restore() {
        send(Reply::Changed {
            result: Err(error),
            running: false,
        });
    }
    let mut running = false;
    let mut live_listener = None;
    let mut diagnostic: Option<Job> = None;
    struct RefreshJob {
        id: u64,
        revision: u64,
        download: tokio::task::JoinHandle<Result<String, String>>,
    }
    enum Event {
        Command(Option<Command>),
        Due(u64),
        Downloaded(Result<String, String>),
    }
    let mut refresh: Option<RefreshJob> = None;
    loop {
        let due = if refresh.is_none() {
            profiles.as_ref().and_then(Store::next_refresh)
        } else {
            None
        };
        let event = runtime.block_on(async {
            tokio::select! {
                command = incoming.recv() => Event::Command(command),
                _ = tokio::time::sleep(due.unwrap_or_default().1), if due.is_some() => {
                    Event::Due(due.unwrap().0)
                }
                result = async { (&mut refresh.as_mut().unwrap().download).await }, if refresh.is_some() => {
                    Event::Downloaded(result.unwrap_or_else(|_| Err("The subscription worker stopped".into())))
                }
            }
        });
        let command = match event {
            Event::Command(Some(command)) => command,
            Event::Command(None) => break,
            Event::Due(id) => {
                if let Some(target) = profiles.as_ref().and_then(|store| store.refresh_target(id)) {
                    refresh = Some(RefreshJob {
                        id: target.id,
                        revision: target.revision,
                        download: runtime.spawn(download_profile(target.url)),
                    });
                }
                continue;
            }
            Event::Downloaded(result) => {
                let job = refresh.take().expect("downloaded subscription has a job");
                if let Some(store) = &mut profiles
                    && store.finish_auto_refresh(job.id, job.revision, result)
                {
                    send(Reply::Refreshed(store.catalog()));
                }
                continue;
            }
        };
        match command {
            command @ (Command::Import(_)
            | Command::ImportSubscription(_)
            | Command::RefreshProfile(_)
            | Command::ActivateProfile(_)
            | Command::RemoveProfile(_)) => {
                let result = profiles
                    .as_mut()
                    .ok_or_else(|| "The saved profile library could not be opened".to_owned())
                    .and_then(|store| {
                        if running {
                            return Err("Stop the local proxy before editing its profiles".into());
                        }
                        match command {
                            Command::Import(source) => {
                                if let Some(candidate) = store.import(source)? {
                                    return Ok(Reply::ScannedQr(candidate));
                                }
                                Ok(())
                            }
                            Command::ImportSubscription(url) => {
                                runtime.block_on(store.subscribe(url))
                            }
                            Command::RefreshProfile(id) => runtime.block_on(store.refresh(id)),
                            Command::ActivateProfile(id) => store.activate(id),
                            Command::RemoveProfile(id) => store.remove(id),
                            _ => unreachable!(),
                        }?;
                        Ok(Reply::Status(Ok(store.catalog())))
                    });
                send(result.unwrap_or_else(|error| Reply::Status(Err(error))));
            }
            Command::SetSubscriptionAutoRefresh(id, enabled) => {
                let result = profiles
                    .as_mut()
                    .ok_or_else(|| "The saved profile library could not be opened".to_owned())
                    .and_then(|store| {
                        store.set_auto_refresh(id, enabled)?;
                        if let Some(job) = refresh.take_if(|job| !enabled && job.id == id) {
                            job.download.abort();
                        }
                        Ok(store.catalog())
                    });
                send(Reply::Status(result));
            }
            Command::Read(query) => {
                let data = runtime.block_on(snapshot(
                    query,
                    running,
                    #[cfg(all(
                        feature = "desktop",
                        any(target_os = "linux", target_os = "macos")
                    ))]
                    unix_proxy.active(),
                ));
                send(Reply::Snapshot(query, data));
            }
            Command::Probe { group, member } => {
                let latency_ms = if running {
                    // Corduit sends the HTTPS probe through the selected outbound.
                    runtime
                        .block_on(core::test_proxy_latency_dto(
                            member.clone(),
                            "https://www.gstatic.com/generate_204".into(),
                            5_000,
                        ))
                        .ok()
                } else {
                    None
                };
                send(Reply::Probed {
                    group,
                    member,
                    latency_ms,
                });
            }
            Command::Appearance(preference) => {
                let value = match preference {
                    Preference::Light => b"light".as_slice(),
                    Preference::Dark => b"dark".as_slice(),
                    Preference::System => b"system".as_slice(),
                };
                let result =
                    replace_file(&directory, APPEARANCE_FILE, |file| file.write_all(value))
                        .map(|()| preference)
                        .map_err(|_| "The appearance preference could not be saved".into());
                send(Reply::Appearance(result));
            }
            Command::Layout(layout) => {
                let result =
                    replace_file(&directory, LAYOUT_FILE, |file| json::write(file, &layout))
                        .map(|()| layout)
                        .map_err(|_| "The layout preferences could not be saved".into());
                send(Reply::Layout(result));
            }
            Command::ProxyOptions(options) => {
                let saved = replace_file(&directory, PROXY_OPTIONS_FILE, |file| {
                    json::write(file, &options)
                });
                let result = saved
                    .map(|()| {
                        proxy_options = options;
                        options
                    })
                    .map_err(|_| "The proxy preferences could not be saved".into());
                send(Reply::ProxyOptions(result));
            }
            Command::Diagnose(request) => {
                if let Some(job) = diagnostic.take() {
                    job.join();
                }
                let reply = send.clone();
                match Job::open(request, live_listener, running, move |result| {
                    reply(Reply::Diagnostic(result.map(Box::new)))
                }) {
                    Ok(job) => diagnostic = Some(job),
                    Err(_) => send(Reply::Diagnostic(Err(
                        "Could not start network diagnostics".into(),
                    ))),
                }
            }
            Command::CancelDiagnostic => {
                if let Some(job) = &diagnostic {
                    job.cancel();
                }
            }
            command => {
                if matches!(command, Command::Stop)
                    && let Some(job) = &diagnostic
                {
                    job.cancel();
                }
                let profile = profiles.as_ref().and_then(Store::active);
                let result = runtime.block_on(change(
                    command,
                    profile,
                    live_listener,
                    &directory,
                    proxy_options,
                    #[cfg(all(
                        feature = "desktop",
                        any(target_os = "linux", target_os = "macos")
                    ))]
                    &mut unix_proxy,
                ));
                let was_running = running;
                running = runtime
                    .block_on(core::is_proxy_running())
                    .unwrap_or(running);
                if !running {
                    live_listener = None;
                } else if !was_running {
                    live_listener = profile.and_then(|profile| http_listener(&profile.info));
                }
                send(Reply::Changed { result, running });
            }
        }
    }
    if let Some(job) = diagnostic {
        job.cancel();
        job.join();
    }
    #[cfg(all(feature = "desktop", any(target_os = "linux", target_os = "macos")))]
    if let Err(error) = unix_proxy.restore() {
        log::error!("Restore the system proxy: {error}");
    }
    if running && let Err(error) = runtime.block_on(core::stop_proxy()) {
        log::error!("Stop the proxy on shutdown: {error}");
    }
    if let Some(job) = refresh {
        job.download.abort();
    }
    runtime.shutdown_timeout(std::time::Duration::from_millis(250));
}

async fn change(
    command: Command,
    profile: Option<&ActiveProfile>,
    #[cfg_attr(
        not(all(
            feature = "desktop",
            any(windows, target_os = "linux", target_os = "macos")
        )),
        allow(unused_variables)
    )]
    live_listener: Option<SocketAddr>,
    directory: &Path,
    proxy_options: core::native::LocalOptions,
    #[cfg(all(feature = "desktop", any(target_os = "linux", target_os = "macos")))]
    unix_proxy: &mut UnixProxy,
) -> Result<(), String> {
    match command {
        Command::Start => {
            let profile = profile.ok_or("Import a profile before starting the proxy")?;
            install_geo_database(directory).await?;
            profile.engine.start_with_options(proxy_options).await.map_err(|_| {
                "Corduit could not start. Check the profile, provider availability and local ports".into()
            })
        }
        Command::Stop => {
            #[cfg(all(feature = "desktop", any(target_os = "linux", target_os = "macos")))]
            unix_proxy.restore()?;
            core::stop_proxy()
                .await
                .map_err(|_| "The local proxy could not stop".into())
        }
        Command::Mode(mode) => core::set_proxy_mode(mode)
            .await
            .map_err(|_| "The routing mode could not change".into()),
        #[cfg(feature = "desktop")]
        Command::Tunnel(enable) => Tunnel::change(enable).await,
        Command::Select { group, member } => core::select_proxy(group, member)
            .await
            .map_err(|_| "The policy selection could not change".into()),
        Command::Close(id) => core::close_active_connection(id)
            .await
            .map(|_| ())
            .map_err(|_| "The connection could not close".into()),
        Command::CloseAll => core::close_all_connections()
            .await
            .map_err(|_| "The connections could not close".into()),
        Command::ClearDns => core::clear_dns_query_events()
            .await
            .map_err(|_| "The DNS history could not be cleared".into()),
        #[cfg(all(feature = "desktop", windows))]
        Command::SystemProxy(enabled) => {
            let port = if enabled {
                Some(
                    live_listener
                        .map(|listener| listener.port())
                        .ok_or("A local HTTP or mixed listener is required")?,
                )
            } else {
                None
            };
            core::native::set_system_proxy(port)
                .await
                .map_err(|error| format!("Windows system proxy: {error}"))
        }
        #[cfg(all(feature = "desktop", any(target_os = "linux", target_os = "macos")))]
        Command::SystemProxy(enabled) => {
            if enabled {
                unix_proxy
                    .enable(live_listener.ok_or("A local HTTP or mixed listener is required")?)
            } else {
                unix_proxy.disable()
            }
        }
        #[cfg(all(
            feature = "desktop",
            not(any(windows, target_os = "linux", target_os = "macos"))
        ))]
        Command::SystemProxy(_) => {
            Err("System proxy settings are unavailable on this platform".into())
        }
        Command::Import(_)
        | Command::ImportSubscription(_)
        | Command::RefreshProfile(_)
        | Command::SetSubscriptionAutoRefresh(_, _)
        | Command::ActivateProfile(_)
        | Command::RemoveProfile(_)
        | Command::Read(_)
        | Command::Appearance(_)
        | Command::Layout(_)
        | Command::ProxyOptions(_)
        | Command::Probe { .. }
        | Command::Diagnose(_)
        | Command::CancelDiagnostic => {
            unreachable!("handled by the worker")
        }
    }
}

async fn install_geo_database(directory: &Path) -> Result<(), String> {
    let path = directory.join(GEO_FILE);
    // Install the shipped version before Corduit creates its route matchers.
    // Comparing the contents also handles replacement of an older asset.
    let current = File::open(&path).ok().and_then(|file| {
        let mut bytes = Vec::with_capacity(GEO_DATABASE.len());
        file.take(GEO_DATABASE.len() as u64 + 1)
            .read_to_end(&mut bytes)
            .ok()?;
        Some(bytes == GEO_DATABASE)
    });
    if current != Some(true) {
        replace_file(directory, GEO_FILE, |file| file.write_all(GEO_DATABASE))
            .map_err(|_| "The bundled GeoIP database could not be installed")?;
    }
    let path = path.to_str().ok_or("Invalid GeoIP database path")?;
    core::set_geoip_database_path(path.to_owned())
        .await
        .map_err(|_| "The bundled GeoIP database could not be loaded".into())
}

async fn read_mode() -> Option<i32> {
    match core::get_proxy_mode().await.ok() {
        Some(0) => {
            core::get_general_snapshot()
                .await
                .ok()
                .map(|settings| match settings.mode.as_str() {
                    "global" => 1,
                    "direct" => 2,
                    _ => 3,
                })
        }
        mode => mode,
    }
}

async fn snapshot(
    query: Query,
    running: bool,
    #[cfg(all(feature = "desktop", any(target_os = "linux", target_os = "macos")))]
    system_proxy: Option<bool>,
) -> Snapshot {
    let (traffic, mode) = if running {
        (core::native::traffic().await.ok(), read_mode().await)
    } else {
        (None, None)
    };
    let detail = match query {
        Query::Overview => Ok(Detail::Overview),
        Query::Groups => core::get_proxy_groups().await.map(Detail::Groups),
        Query::Connections(offset) => core::get_connection_window(offset)
            .await
            .map(Detail::Connections),
        Query::Rules(offset) => core::get_rules_window(offset, RULE_PAGE, false)
            .await
            .map(Detail::Rules),
        Query::Logs(offset) => core::get_log_window(offset, "all".into(), Vec::new())
            .await
            .map(Detail::Logs),
        Query::Dns(offset) => core::get_dns_query_window(offset, String::new(), "all".into())
            .await
            .map(Detail::Dns),
    };
    Snapshot {
        traffic,
        mode,
        #[cfg(feature = "desktop")]
        tunnel: Tunnel::read().await.ok(),
        #[cfg(all(feature = "desktop", windows))]
        system_proxy: core::native::system_proxy_active().await.ok(),
        #[cfg(all(feature = "desktop", any(target_os = "linux", target_os = "macos")))]
        system_proxy,
        #[cfg(all(
            feature = "desktop",
            not(any(windows, target_os = "linux", target_os = "macos"))
        ))]
        system_proxy: None,
        detail: detail.map_err(|_| "The engine could not read this diagnostic view".into()),
    }
}

#[cfg(feature = "desktop")]
pub fn system_proxy_supported() -> bool {
    #[cfg(any(target_os = "linux", target_os = "macos"))]
    {
        UnixProxy::supported()
    }
    #[cfg(not(any(target_os = "linux", target_os = "macos")))]
    {
        cfg!(windows)
    }
}

pub fn http_listener(profile: &Profile) -> Option<SocketAddr> {
    profile
        .listeners
        .iter()
        .find(|listener| matches!(listener.protocol, "HTTP" | "HTTP / SOCKS5"))
        .map(|listener| listener.address)
}

fn read_document(file: File, limit: usize) -> Result<String, String> {
    String::from_utf8(read_bytes(file, limit)?).map_err(|_| "The profile must be UTF-8 text".into())
}

fn read_bytes(file: File, limit: usize) -> Result<Vec<u8>, String> {
    let mut bytes = Vec::new();
    file.take(limit as u64 + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| "The profile could not be read")?;
    if bytes.len() > limit {
        return Err("The profile exceeds 16 MiB".into());
    }
    Ok(bytes)
}

fn load_profile(path: &Path) -> Result<Option<ActiveProfile>, String> {
    let file = match File::open(path) {
        Ok(file) => file,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(_) => return Err("The saved profile could not be opened".into()),
    };
    let content = read_document(file, MAX_PROFILE_BYTES + MAX_NAME_BYTES + 1)?;
    let (name, document) = content.split_once('\n').ok_or("Invalid saved profile")?;
    ActiveProfile::parse(file_name(name), document).map(Some)
}

fn replace_file(
    directory: &Path,
    name: &str,
    write: impl FnOnce(&mut File) -> std::io::Result<()>,
) -> std::io::Result<()> {
    fs::create_dir_all(directory)?;
    let mut staging = tempfile::NamedTempFile::new_in(directory)?;
    write(staging.as_file_mut())?;
    staging.as_file().sync_all()?;
    staging.persist(directory.join(name))?;
    Ok(())
}

pub fn load_layout(directory: &Path) -> Option<LayoutPreferences> {
    let file = File::open(directory.join(LAYOUT_FILE)).ok()?;
    nextjson::from_reader(json::Io(file)).ok()
}

#[cfg(all(test, feature = "desktop"))]
mod tests {
    use super::*;

    #[test]
    fn invalid_profile_import_preserves_the_active_profile() {
        let directory = tempfile::tempdir().unwrap();
        let incoming = directory.path().join("fixture.yaml");
        fs::write(
            &incoming,
            b"mixed-port: 46836\nproxies: []\nrules:\n  - MATCH,DIRECT\n",
        )
        .unwrap();
        let mut store = Store::open(directory.path()).unwrap();
        store.import(Source::Path(incoming.clone())).unwrap();
        let profile = store.catalog();

        fs::write(&incoming, b"mixed-port: [").unwrap();
        assert!(store.import(Source::Path(incoming)).is_err());
        drop(store);
        let restored = Store::open(directory.path()).unwrap().catalog();
        assert_eq!(restored.selected, profile.selected);
        assert_eq!(restored.entries, profile.entries);
        assert_eq!(
            restored.profile.unwrap().listeners[0].address,
            profile.profile.unwrap().listeners[0].address
        );
    }
}
