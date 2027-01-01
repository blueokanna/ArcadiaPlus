use std::collections::VecDeque;
use std::path::PathBuf;
use std::sync::Arc;

use rust_lib_arcadiaplus::clock::MonotonicInstant;
use rust_lib_arcadiaplus::native::Traffic;
use tzcraft::Duration;

use crate::engine::{Client, Command, Detail, Profile, Query, Reply, Source};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Language(pub bool);

impl Language {
    pub fn from_tag(tag: &str) -> Self {
        Self(
            tag.split(['-', '_'])
                .next()
                .is_some_and(|part| part.eq_ignore_ascii_case("zh")),
        )
    }

    pub fn get<'a>(self, en: &'a str, zh: &'a str) -> &'a str {
        if self.0 { zh } else { en }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Page {
    Overview,
    Proxies,
    Profiles,
    Activity,
    Settings,
    Rules,
    Logs,
}

impl Page {
    pub const ALL: [Self; 5] = [
        Self::Overview,
        Self::Proxies,
        Self::Profiles,
        Self::Activity,
        Self::Settings,
    ];

    pub fn label(self, language: Language) -> &'static str {
        match self {
            Self::Overview => language.get("Home", "首页"),
            Self::Profiles => language.get("Profiles", "配置"),
            Self::Proxies => language.get("Proxies", "代理"),
            Self::Activity => language.get("Requests", "请求"),
            Self::Settings => language.get("Settings", "设置"),
            Self::Rules => language.get("Rule diagnostics", "规则诊断"),
            Self::Logs => language.get("Logs", "日志"),
        }
    }
}

pub struct App {
    client: Client,
    pub page: Page,
    pub parent: Option<Page>,
    activity: Query,
    diagnostic_offset: u32,
    pub profile: Option<Profile>,
    pub running: bool,
    pub pending: bool,
    pub error: Option<String>,
    pub traffic: Option<Traffic>,
    pub rates: VecDeque<[u64; 2]>,
    pub mode: Option<i32>,
    #[cfg(windows)]
    pub system_proxy: bool,
    pub probe: Option<(String, String, Option<u64>)>,
    pub detail: Option<Result<Detail, String>>,
    pub detail_query: Option<Query>,
    reading: Option<Query>,
    refresh_requested: bool,
    next_read: MonotonicInstant,
    pub language: Language,
    pub appearance: crate::appearance::Preference,
}

impl App {
    #[cfg(feature = "desktop")]
    pub fn shutdown(self) {
        self.client.shutdown();
    }

    pub fn new(path: PathBuf, wake: Arc<dyn Fn() + Send + Sync>) -> std::io::Result<Self> {
        Ok(Self {
            client: Client::open(path, wake)?,
            page: Page::Overview,
            parent: None,
            activity: Query::Connections(0),
            diagnostic_offset: 0,
            profile: None,
            running: false,
            pending: true,
            error: None,
            traffic: None,
            rates: VecDeque::with_capacity(60),
            mode: None,
            #[cfg(windows)]
            system_proxy: false,
            probe: None,
            detail: None,
            detail_query: None,
            reading: None,
            refresh_requested: false,
            next_read: MonotonicInstant::now(),
            language: Language::default(),
            appearance: crate::appearance::Preference::System,
        })
    }

    pub fn import(&mut self, source: Source) {
        self.command(Command::Import(source));
    }

    pub fn error(&mut self, error: &str) {
        self.error = Some(error.to_owned());
    }

    pub fn command(&mut self, command: Command) {
        if self.pending {
            return;
        }
        if self.client.commands.try_send(command).is_ok() {
            self.pending = true;
            self.error = None;
        } else {
            self.error("The engine worker is unavailable");
        }
    }

    pub fn navigate(&mut self, page: Page) {
        if self.page != page {
            self.parent = match page {
                Page::Rules | Page::Logs => Some(self.parent.unwrap_or(self.page)),
                _ => None,
            };
            self.page = page;
            self.diagnostic_offset = 0;
            self.next_read = MonotonicInstant::now();
        }
    }

    pub fn set_activity(&mut self, query: Query) {
        if self.query() == query {
            return;
        }
        match (self.page, query) {
            (Page::Activity, Query::Connections(_) | Query::Dns(_)) => self.activity = query,
            (Page::Rules, Query::Rules(offset)) | (Page::Logs, Query::Logs(offset)) => {
                self.diagnostic_offset = offset;
            }
            _ => return,
        }
        self.next_read = MonotonicInstant::now();
    }

    pub fn refresh_now(&mut self) {
        self.refresh_requested = true;
        self.next_read = MonotonicInstant::now();
    }

    pub fn query(&self) -> Query {
        match self.page {
            Page::Overview | Page::Profiles | Page::Settings => Query::Overview,
            Page::Proxies => Query::Groups,
            Page::Activity => self.activity,
            Page::Rules => Query::Rules(self.diagnostic_offset),
            Page::Logs => Query::Logs(self.diagnostic_offset),
        }
    }

    pub fn refresh(&mut self) -> (bool, Option<Duration>) {
        let mut changed = false;
        loop {
            match self.client.replies.try_recv() {
                Ok(Reply::Status(result)) => {
                    changed = true;
                    self.pending = false;
                    match result {
                        Ok(profile) => self.profile = profile,
                        Err(error) => self.error = Some(error),
                    }
                }
                Ok(Reply::Changed { result, running }) => {
                    changed = true;
                    self.pending = false;
                    self.running = running;
                    self.error = result.err();
                    if !running {
                        self.traffic = None;
                        self.rates.clear();
                        self.mode = None;
                        self.probe = None;
                    }
                    self.detail_query = None;
                    self.next_read = MonotonicInstant::now();
                }
                Ok(Reply::Appearance(result)) => {
                    changed = true;
                    self.pending = false;
                    match result {
                        Ok(preference) => self.appearance = preference,
                        Err(error) => self.error = Some(error),
                    }
                }
                Ok(Reply::LoadedAppearance(preference)) => {
                    changed |= self.appearance != preference;
                    self.appearance = preference;
                }
                Ok(Reply::Probed {
                    group,
                    member,
                    latency_ms,
                }) => {
                    changed = true;
                    self.pending = false;
                    self.probe = Some((group, member, latency_ms));
                }
                Ok(Reply::Snapshot(query, snapshot)) => {
                    self.reading = None;
                    if query == self.query() {
                        changed = true;
                        if let Some(stats) = &snapshot.traffic {
                            if self.rates.len() == 60 {
                                self.rates.pop_front();
                            }
                            self.rates
                                .push_back([stats.stats.download_speed, stats.stats.upload_speed]);
                        }
                        self.traffic = snapshot.traffic;
                        self.mode = snapshot.mode;
                        #[cfg(windows)]
                        if let Some(active) = snapshot.system_proxy {
                            self.system_proxy = active;
                        }
                        self.detail = Some(snapshot.detail);
                        self.detail_query = Some(query);
                        self.next_read = MonotonicInstant::after(Duration::from_seconds(1));
                    }
                }
                Err(std::sync::mpsc::TryRecvError::Empty) => break,
                Err(std::sync::mpsc::TryRecvError::Disconnected) => {
                    const STOPPED: &str = "The engine worker has stopped";
                    changed |= self.pending || self.error.as_deref() != Some(STOPPED);
                    self.pending = false;
                    self.error(STOPPED);
                    return (changed, None);
                }
            }
        }
        let query = self.query();
        let wants_data = self.refresh_requested
            || match self.page {
                Page::Overview | Page::Proxies => self.running,
                Page::Activity | Page::Rules | Page::Logs => {
                    self.running || self.detail_query != Some(query)
                }
                #[cfg(windows)]
                Page::Settings => self.running || self.detail_query != Some(query),
                Page::Profiles => false,
                #[cfg(not(windows))]
                Page::Settings => false,
            };
        if self.pending || self.reading.is_some() || !wants_data {
            return (changed, None);
        }
        let delay = self
            .next_read
            .saturating_duration_since(MonotonicInstant::now());
        if delay.is_zero() {
            if self.client.commands.try_send(Command::Read(query)).is_ok() {
                self.reading = Some(query);
                self.refresh_requested = false;
            }
            return (changed, None);
        }
        (changed, Some(delay))
    }

    pub fn detail_for(&self, query: Query) -> Option<&Result<Detail, String>> {
        self.detail
            .as_ref()
            .filter(|_| self.detail_query == Some(query))
    }
}

pub fn byte_count(bytes: u64) -> String {
    let mut value = bytes as f64;
    let mut unit = "B";
    for next in ["KiB", "MiB", "GiB", "TiB", "PiB", "EiB"] {
        if value < 1024.0 {
            break;
        }
        value /= 1024.0;
        unit = next;
    }
    if unit == "B" {
        format!("{bytes} {unit}")
    } else {
        format!("{value:.1} {unit}")
    }
}
