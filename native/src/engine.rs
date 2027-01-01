use std::fs::{self, File};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, mpsc};

use crate::appearance::Preference;
use rust_lib_arcadiaplus as core;
use rust_lib_arcadiaplus::native::{Listener, LocalProfile, MAX_PROFILE_BYTES};

const PROFILE_FILE: &str = "active-profile";
const APPEARANCE_FILE: &str = "appearance";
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
}

pub enum Source {
    #[cfg(feature = "desktop")]
    Path(PathBuf),
    #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
    File(File, String),
}

impl Source {
    fn open(self) -> Result<(File, String), String> {
        match self {
            #[cfg(feature = "desktop")]
            Self::Path(path) => {
                let name = path.file_name().map(|value| value.to_string_lossy());
                let name = file_name(name.as_deref().unwrap_or_default());
                let file = File::open(path).map_err(|_| "The profile could not be opened")?;
                Ok((file, name))
            }
            #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
            Self::File(file, name) => Ok((file, file_name(&name))),
        }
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
            },
            engine,
        })
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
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
    #[cfg(windows)]
    pub system_proxy: Option<bool>,
    pub detail: Result<Detail, String>,
}

pub enum Command {
    Import(Source),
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
    #[cfg(windows)]
    SystemProxy(bool),
    Appearance(Preference),
    Read(Query),
}

pub enum Reply {
    LoadedAppearance(Preference),
    Status(Result<Option<Profile>, String>),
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
}

pub struct Client {
    pub commands: mpsc::SyncSender<Command>,
    pub replies: mpsc::Receiver<Reply>,
    #[cfg(feature = "desktop")]
    worker: std::thread::JoinHandle<()>,
}

impl Client {
    pub fn open(directory: PathBuf, wake: Arc<dyn Fn() + Send + Sync>) -> std::io::Result<Self> {
        let (commands, incoming) = mpsc::sync_channel(4);
        let (outgoing, replies) = mpsc::channel();
        let worker = std::thread::Builder::new()
            .name("arcadia-engine".into())
            .spawn(move || {
                serve(directory, incoming, |reply| {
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

fn serve(directory: PathBuf, incoming: mpsc::Receiver<Command>, send: impl Fn(Reply)) {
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
    let mut profile = match load_profile(&directory) {
        Ok(profile) => {
            send(Reply::Status(Ok(profile
                .as_ref()
                .map(|item| item.info.clone()))));
            profile
        }
        Err(error) => {
            send(Reply::Status(Err(error)));
            None
        }
    };
    let mut running = false;
    for command in incoming {
        match command {
            Command::Import(source) => {
                let result = if running {
                    Err("Stop the local proxy before replacing its profile".into())
                } else {
                    import_profile(&directory, source).map(|imported| {
                        let info = imported.info.clone();
                        profile = Some(imported);
                        Some(info)
                    })
                };
                send(Reply::Status(result));
            }
            Command::Read(query) => {
                let data = runtime.block_on(snapshot(query, running));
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
            command => {
                let result = runtime.block_on(change(command, profile.as_ref(), &directory));
                running = runtime
                    .block_on(core::is_proxy_running())
                    .unwrap_or(running);
                send(Reply::Changed { result, running });
            }
        }
    }
    if running && let Err(error) = runtime.block_on(core::stop_proxy()) {
        log::error!("Stop the proxy on shutdown: {error}");
    }
}

async fn change(
    command: Command,
    profile: Option<&ActiveProfile>,
    directory: &Path,
) -> Result<(), String> {
    match command {
        Command::Start => {
            let profile = profile.ok_or("Import a profile before starting the proxy")?;
            install_geo_database(directory).await?;
            profile.engine.start().await.map_err(|_| {
                "Corduit could not start. Check the profile, provider availability and local ports".into()
            })
        }
        Command::Stop => core::stop_proxy()
            .await
            .map_err(|_| "The local proxy could not stop".into()),
        Command::Mode(mode) => core::set_proxy_mode(mode)
            .await
            .map_err(|_| "The routing mode could not change".into()),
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
        #[cfg(windows)]
        Command::SystemProxy(enabled) => {
            let port = if enabled {
                Some(
                    profile
                        .and_then(|profile| system_proxy_port(&profile.info))
                        .ok_or("A local HTTP or mixed listener is required")?,
                )
            } else {
                None
            };
            core::native::set_system_proxy(port)
                .await
                .map_err(|error| format!("Windows system proxy: {error}"))
        }
        Command::Import(_) | Command::Read(_) | Command::Appearance(_) | Command::Probe { .. } => {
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

async fn snapshot(query: Query, running: bool) -> Snapshot {
    let (traffic, mode) = if running {
        let mode = match core::get_proxy_mode().await.ok() {
            Some(0) => core::get_general_snapshot().await.ok().map(|settings| {
                match settings.mode.as_str() {
                    "global" => 1,
                    "direct" => 2,
                    _ => 3,
                }
            }),
            mode => mode,
        };
        (core::native::traffic().await.ok(), mode)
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
        #[cfg(windows)]
        system_proxy: core::native::system_proxy_active().await.ok(),
        detail: detail.map_err(|_| "The engine could not read this diagnostic view".into()),
    }
}

#[cfg(windows)]
pub fn system_proxy_port(profile: &Profile) -> Option<u16> {
    profile
        .listeners
        .iter()
        .find(|listener| matches!(listener.protocol, "HTTP" | "HTTP / SOCKS5"))
        .map(|listener| listener.address.port())
}

fn read_document(file: File, limit: usize) -> Result<String, String> {
    let mut bytes = Vec::new();
    file.take(limit as u64 + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| "The profile could not be read")?;
    if bytes.len() > limit {
        return Err("The profile exceeds 16 MiB".into());
    }
    String::from_utf8(bytes).map_err(|_| "The profile must be UTF-8 text".into())
}

fn load_profile(directory: &Path) -> Result<Option<ActiveProfile>, String> {
    let file = match File::open(directory.join(PROFILE_FILE)) {
        Ok(file) => file,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(_) => return Err("The saved profile could not be opened".into()),
    };
    let content = read_document(file, MAX_PROFILE_BYTES + MAX_NAME_BYTES + 1)?;
    let (name, document) = content.split_once('\n').ok_or("Invalid saved profile")?;
    ActiveProfile::parse(file_name(name), document).map(Some)
}

fn import_profile(directory: &Path, source: Source) -> Result<ActiveProfile, String> {
    let (file, name) = source.open()?;
    let document = read_document(file, MAX_PROFILE_BYTES)?;
    let profile = ActiveProfile::parse(name, &document)?;

    replace_file(directory, PROFILE_FILE, |file| {
        writeln!(file, "{}", profile.info.name)?;
        file.write_all(document.as_bytes())
    })
    .map_err(|_| "The profile could not be saved")?;
    Ok(profile)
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

#[cfg(all(test, feature = "desktop"))]
mod tests {
    use super::*;

    #[test]
    fn invalid_profile_import_preserves_the_active_profile() {
        let directory = tempfile::tempdir().unwrap();
        let incoming = directory.path().join("fixture.yaml");
        let saved = directory.path().join(PROFILE_FILE);
        fs::write(
            &incoming,
            b"mixed-port: 46836\nproxies: []\nrules:\n  - MATCH,DIRECT\n",
        )
        .unwrap();
        let profile = import_profile(directory.path(), Source::Path(incoming.clone())).unwrap();
        let original = fs::read(&saved).unwrap();

        fs::write(&incoming, b"mixed-port: [").unwrap();
        assert!(import_profile(directory.path(), Source::Path(incoming)).is_err());
        assert_eq!(fs::read(&saved).unwrap(), original);
        let restored = load_profile(directory.path()).unwrap().unwrap();
        assert_eq!(restored.info.name, profile.info.name);
        assert_eq!(
            restored.info.listeners[0].address,
            profile.info.listeners[0].address
        );
    }
}
