use std::collections::VecDeque;
use std::path::PathBuf;
use std::sync::Arc;

use rust_lib_arcadiaplus::clock::MonotonicInstant;
use rust_lib_arcadiaplus::native::Traffic;
use tzcraft::Duration;

use crate::diagnostics::{ExitLookup, Observation, Reading, Request, SERVICES};
use crate::engine::{
    Catalog, Client, Command, Detail, Profile, ProfileEntry, QrCandidate, Query, Reply, Source,
};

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

#[derive(Clone, Copy, Debug, Eq, PartialEq, nextjson::NsonSerialize, nextjson::NsonDeserialize)]
#[nextjson(rename_all = "snake_case")]
pub enum Page {
    Overview,
    Proxies,
    Profiles,
    Activity,
    Settings,
    DashboardLayout,
    Rules,
    Logs,
    ProfileImport,
    NavigationAppearance,
    ThemeMode,
    BasicConfiguration,
    AdvancedConfiguration,
    DnsSettings,
    SnifferSettings,
    NetworkSettings,
    About,
}

impl Page {
    pub const ALL: [Self; 5] = [
        Self::Overview,
        Self::Proxies,
        Self::Profiles,
        Self::Activity,
        Self::Settings,
    ];

    pub fn destination_index(self) -> Option<usize> {
        Self::ALL.iter().position(|&page| page == self)
    }

    pub fn is_sheet(self) -> bool {
        matches!(
            self,
            Self::DashboardLayout | Self::ProfileImport | Self::ThemeMode
        )
    }

    pub fn label(self, language: Language) -> &'static str {
        match self {
            Self::Overview => language.get("Home", "首页"),
            Self::Profiles => language.get("Profiles", "配置"),
            Self::Proxies => language.get("Proxies", "代理"),
            Self::Activity => language.get("Requests", "请求"),
            Self::Settings => language.get("Settings", "设置"),
            Self::DashboardLayout => language.get("Dashboard layout", "首页布局"),
            Self::Rules => language.get("Rule diagnostics", "规则诊断"),
            Self::Logs => language.get("Logs", "日志"),
            Self::ProfileImport => language.get("Add Profile", "添加配置"),
            Self::NavigationAppearance => language.get("Navigation appearance", "导航外观"),
            Self::ThemeMode => language.get("Theme Mode", "主题模式"),
            Self::BasicConfiguration => language.get("Basic Configuration", "基础配置"),
            Self::AdvancedConfiguration => language.get("Advanced Configuration", "高级配置"),
            Self::DnsSettings => language.get("DNS Settings", "DNS 设置"),
            Self::SnifferSettings => language.get("Sniffer Settings", "嗅探设置"),
            Self::NetworkSettings => language.get("Network Settings", "网络设置"),
            Self::About => language.get("About", "关于"),
        }
    }
}

#[cfg(target_os = "android")]
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum AndroidVpn {
    #[default]
    Off,
    Starting,
    Active,
    Stopping,
    Failed,
}

pub struct App {
    client: Client,
    pub page: Page,
    pub parent: Option<Page>,
    activity: Query,
    diagnostic_offset: u32,
    pub profile: Option<Profile>,
    pub live_profile: Option<Profile>,
    pub profiles: Vec<ProfileEntry>,
    pub selected_profile: Option<u64>,
    pub removing_profile: Option<u64>,
    pub qr_candidate: Option<QrCandidate>,
    pub running: bool,
    pub pending: bool,
    #[cfg(target_os = "android")]
    pub vpn: AndroidVpn,
    pub error: Option<String>,
    pub traffic: Option<Traffic>,
    pub rates: VecDeque<[u64; 2]>,
    pub mode: Option<i32>,
    #[cfg(feature = "desktop")]
    pub system_proxy: bool,
    #[cfg(feature = "desktop")]
    pub system_proxy_supported: bool,
    #[cfg(feature = "desktop")]
    pub tunnel: crate::engine::Tunnel,
    pub probe: Option<(String, String, Option<u64>)>,
    pub proxy_group: Option<String>,
    pub diagnostic: Option<Request>,
    pub diagnostic_cancelled: bool,
    pub services: Option<(bool, [Option<Observation>; SERVICES.len()])>,
    pub exit: Option<ExitLookup>,
    pub exit_lookup_failed: bool,
    pub clipboard_address: Option<std::net::IpAddr>,
    pub speed: Option<rust_lib_arcadiaplus::SpeedMeasurement>,
    pub detail: Option<Result<Detail, String>>,
    pub detail_query: Option<Query>,
    reading: Option<Query>,
    refresh_requested: bool,
    next_read: MonotonicInstant,
    pub language: Language,
    pub appearance: crate::appearance::Preference,
    pub layout: crate::appearance::LayoutPreferences,
    pub proxy_options: rust_lib_arcadiaplus::native::LocalOptions,
    pub dashboard_draft: Option<crate::appearance::LayoutPreferences>,
    saving_dashboard: bool,
    #[cfg(feature = "desktop")]
    pub renderer_description: String,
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
            live_profile: None,
            profiles: Vec::new(),
            selected_profile: None,
            removing_profile: None,
            qr_candidate: None,
            running: false,
            pending: true,
            #[cfg(target_os = "android")]
            vpn: AndroidVpn::Off,
            error: None,
            traffic: None,
            rates: VecDeque::with_capacity(60),
            mode: None,
            #[cfg(feature = "desktop")]
            system_proxy: false,
            #[cfg(feature = "desktop")]
            system_proxy_supported: crate::engine::system_proxy_supported(),
            #[cfg(feature = "desktop")]
            tunnel: crate::engine::Tunnel::Off,
            probe: None,
            proxy_group: None,
            diagnostic: None,
            diagnostic_cancelled: false,
            services: None,
            exit: None,
            exit_lookup_failed: false,
            clipboard_address: None,
            speed: None,
            detail: None,
            detail_query: None,
            reading: None,
            refresh_requested: false,
            next_read: MonotonicInstant::now(),
            language: Language::default(),
            appearance: crate::appearance::Preference::System,
            layout: crate::appearance::LayoutPreferences::default(),
            proxy_options: rust_lib_arcadiaplus::native::LocalOptions::default(),
            dashboard_draft: None,
            saving_dashboard: false,
            #[cfg(feature = "desktop")]
            renderer_description: String::new(),
        })
    }

    pub fn import(&mut self, source: Source) {
        self.command(Command::Import(source));
    }

    #[cfg(target_os = "android")]
    pub fn vpn_mtu(&self) -> Option<u16> {
        let profile = self.live_profile.as_ref()?;
        profile
            .listeners
            .iter()
            .any(|listener| matches!(listener.protocol, "SOCKS5" | "HTTP / SOCKS5"))
            .then_some(profile.vpn_mtu)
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

    pub fn diagnose(&mut self, request: Request) {
        if self.diagnostic.is_none()
            && !self.pending
            && self
                .client
                .commands
                .try_send(Command::Diagnose(request))
                .is_ok()
        {
            self.error = None;
            self.diagnostic = Some(request);
            self.diagnostic_cancelled = false;
        }
    }

    pub fn cancel_diagnostic(&mut self) {
        if self.diagnostic.is_some()
            && self
                .client
                .commands
                .try_send(Command::CancelDiagnostic)
                .is_ok()
        {
            self.diagnostic_cancelled = true;
        }
    }

    pub fn navigate(&mut self, page: Page) {
        if self.page != page && !self.saving_dashboard {
            self.removing_profile = None;
            self.qr_candidate = None;
            self.dashboard_draft = (page == Page::DashboardLayout).then(|| self.layout.clone());
            self.parent = match page {
                Page::Rules
                | Page::Logs
                | Page::DashboardLayout
                | Page::ProfileImport
                | Page::NavigationAppearance
                | Page::ThemeMode
                | Page::BasicConfiguration
                | Page::AdvancedConfiguration
                | Page::DnsSettings
                | Page::SnifferSettings
                | Page::NetworkSettings
                | Page::About => Some(self.parent.unwrap_or(self.page)),
                _ => None,
            };
            self.page = page;
            self.diagnostic_offset = 0;
            self.next_read = MonotonicInstant::now();
        }
    }

    pub fn save_dashboard(&mut self) {
        if !self.pending
            && let Some(layout) = self.dashboard_draft.clone()
        {
            self.command(Command::Layout(layout));
            self.saving_dashboard = self.pending;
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
            Page::Proxies => Query::Groups,
            Page::Activity => self.activity,
            Page::Rules => Query::Rules(self.diagnostic_offset),
            Page::Logs => Query::Logs(self.diagnostic_offset),
            _ => Query::Overview,
        }
    }

    fn apply_catalog(&mut self, catalog: Catalog) {
        if self.selected_profile != catalog.selected {
            self.proxy_group = None;
        }
        self.profile = catalog.profile;
        self.profiles = catalog.entries;
        self.selected_profile = catalog.selected;
    }

    pub(crate) fn review_qr(&mut self, candidate: QrCandidate) {
        if self.page == Page::Profiles && !self.running && !self.pending {
            self.navigate(Page::ProfileImport);
            self.qr_candidate = Some(candidate);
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
                        Ok(catalog) => self.apply_catalog(catalog),
                        Err(error) => self.error = Some(error),
                    }
                }
                Ok(Reply::Refreshed(catalog)) => {
                    self.apply_catalog(catalog);
                    changed = true;
                }
                Ok(Reply::ScannedQr(candidate)) => {
                    self.pending = false;
                    self.review_qr(candidate);
                    changed = true;
                }
                Ok(Reply::Changed { result, running }) => {
                    changed = true;
                    self.pending = false;
                    if running && !self.running {
                        self.live_profile.clone_from(&self.profile);
                    }
                    self.running = running;
                    self.error = result.err();
                    if !running {
                        self.live_profile = None;
                        self.traffic = None;
                        self.rates.clear();
                        self.mode = None;
                        self.probe = None;
                        #[cfg(feature = "desktop")]
                        if self.error.is_none() {
                            self.tunnel = crate::engine::Tunnel::Off;
                        }
                    }
                    self.detail_query = None;
                    self.refresh_requested = true;
                    self.next_read = MonotonicInstant::now();
                }
                Ok(Reply::Appearance(result)) => {
                    changed = true;
                    self.pending = false;
                    match result {
                        Ok(preference) => {
                            self.appearance = preference;
                            if self.page == Page::ThemeMode {
                                self.navigate(Page::Settings);
                            }
                        }
                        Err(error) => self.error = Some(error),
                    }
                }
                Ok(Reply::LoadedAppearance(preference)) => {
                    changed |= self.appearance != preference;
                    self.appearance = preference;
                }
                Ok(Reply::LoadedLayout(layout)) => {
                    changed |= self.layout != layout;
                    self.layout = layout;
                }
                Ok(Reply::Layout(result)) => {
                    changed = true;
                    self.pending = false;
                    let saved_dashboard = std::mem::take(&mut self.saving_dashboard);
                    match result {
                        Ok(layout) => {
                            self.layout = layout;
                            if saved_dashboard && self.page == Page::DashboardLayout {
                                self.navigate(Page::Overview);
                            }
                        }
                        Err(error) => self.error = Some(error),
                    }
                }
                Ok(Reply::LoadedProxyOptions(options)) => {
                    changed |= self.proxy_options != options;
                    self.proxy_options = options;
                }
                Ok(Reply::ProxyOptions(result)) => {
                    changed = true;
                    self.pending = false;
                    match result {
                        Ok(options) => self.proxy_options = options,
                        Err(error) => self.error = Some(error),
                    }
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
                Ok(Reply::Diagnostic(result)) => {
                    changed = true;
                    let request = self.diagnostic.take();
                    if !std::mem::take(&mut self.diagnostic_cancelled) {
                        match result.map(|reading| *reading) {
                            Ok(Reading::Services { proxy, readings }) => {
                                self.services = Some((proxy, readings))
                            }
                            Ok(Reading::Exit(result)) => {
                                self.exit = Some(result);
                                self.exit_lookup_failed = false;
                            }
                            Ok(Reading::Speed(result)) => self.speed = Some(result),
                            Err(_) if request == Some(Request::Exit) => {
                                self.exit_lookup_failed = true
                            }
                            Err(error) if !error.is_empty() => self.error = Some(error),
                            Err(_) => {}
                        }
                    }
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
                        #[cfg(feature = "desktop")]
                        if let Some(active) = snapshot.system_proxy {
                            self.system_proxy = active;
                        }
                        #[cfg(feature = "desktop")]
                        if let Some(tunnel) = snapshot.tunnel {
                            self.tunnel = tunnel;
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
                Page::Overview | Page::DashboardLayout => self.running,
                Page::Proxies => self.running,
                Page::Activity | Page::Rules | Page::Logs => {
                    self.running || self.detail_query != Some(query)
                }
                #[cfg(feature = "desktop")]
                Page::NetworkSettings => self.running || self.detail_query != Some(query),
                _ => false,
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
