use std::mem::{Discriminant, discriminant};

use nextjson::{NsonDeserialize, NsonSerialize};
use rust_lib_arcadiaplus::native::{DIAGNOSTIC_PAGE_SIZE, DnsMode, LocalOptions, LogLevel};

#[cfg(feature = "experimental-opengl")]
use crate::appearance::RendererPreference;
use crate::appearance::{
    Colors, DashboardSection, LayoutPreferences, NavigationMaterial, Preference,
};
use crate::diagnostics::{Request, SERVICES};
use crate::engine::{Command, Detail, Query, RULE_PAGE};
use crate::model::{App, Language, Page, byte_count};
use crate::renderer::chart::{ChartLayout, LAYOUT as TRAFFIC_LAYOUT};
use crate::session::ChartData;

#[derive(Debug, NsonSerialize, NsonDeserialize)]
#[nextjson(rename_all = "snake_case")]
pub enum Action {
    Navigate(Page),
    Activity(Query),
    Rules,
    Refresh,
    Import,
    ImportSubscription,
    ImportClipboard,
    ImportQrImage,
    #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
    ScanQr,
    AcceptQr,
    RefreshProfile(u64),
    SetSubscriptionAutoRefresh(u64, bool),
    ActivateProfile(u64),
    AskRemoveProfile(u64),
    ConfirmRemoveProfile(u64),
    CancelRemoveProfile,
    Start,
    Stop,
    Mode(i32),
    OpenGroup(String),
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
    CopyExitV4,
    CopyExitV6,
    #[cfg(target_os = "android")]
    AndroidVpn,
    #[cfg(feature = "desktop")]
    SystemProxy(bool),
    #[cfg(feature = "desktop")]
    Tunnel(bool),
    Appearance(Preference),
    #[cfg(feature = "experimental-opengl")]
    Renderer(RendererPreference),
    NavigationMaterial(NavigationMaterial),
    NavigationBottom(bool),
    NavigationReset,
    ProxyOptions(LocalOptions),
    ToggleDashboardSection(DashboardSection),
    DashboardDensity(bool),
    DashboardReset,
    DashboardSave,
    Dismiss,
}

#[derive(Clone, Copy, Default, PartialEq, Eq)]
#[repr(i32)]
pub enum HostAction {
    #[default]
    None = 0,
    PickProfile = 1,
    SubscriptionUrl = 2,
    CopyText = 4,
    Clipboard = 3,
    #[cfg(target_os = "android")]
    StartVpn = 5,
    #[cfg(target_os = "android")]
    StopVpn = 6,
    PickQrImage = 7,
    #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
    ScanQr = 8,
}

impl Action {
    pub fn activate(self, app: &mut App) -> HostAction {
        match self {
            Self::Navigate(page) => app.navigate(page),
            Self::Activity(
                query @ (Query::Connections(_) | Query::Rules(_) | Query::Logs(_) | Query::Dns(_)),
            ) => {
                app.set_activity(query);
            }
            Self::Rules => app.navigate(Page::Rules),
            Self::Refresh => {
                app.refresh_now();
                if app.page == Page::Overview {
                    app.diagnose(Request::Exit);
                }
            }
            Self::Import if !app.pending && !app.running => {
                app.removing_profile = None;
                app.navigate(Page::Profiles);
                return HostAction::PickProfile;
            }
            Self::ImportSubscription
                if matches!(app.page, Page::Profiles | Page::ProfileImport)
                    && !app.pending
                    && !app.running =>
            {
                app.removing_profile = None;
                app.navigate(Page::Profiles);
                return HostAction::SubscriptionUrl;
            }
            Self::ImportClipboard
                if app.page == Page::ProfileImport && !app.pending && !app.running =>
            {
                app.navigate(Page::Profiles);
                return HostAction::Clipboard;
            }
            Self::ImportQrImage
                if app.page == Page::ProfileImport && !app.pending && !app.running =>
            {
                app.navigate(Page::Profiles);
                return HostAction::PickQrImage;
            }
            #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
            Self::ScanQr if app.page == Page::ProfileImport && !app.pending && !app.running => {
                app.navigate(Page::Profiles);
                return HostAction::ScanQr;
            }
            Self::AcceptQr if app.page == Page::ProfileImport && !app.pending && !app.running => {
                if let Some(candidate) = app.qr_candidate.take() {
                    app.navigate(Page::Profiles);
                    app.command(candidate.accept());
                }
            }
            Self::RefreshProfile(id) if app.page == Page::Profiles && !app.running => {
                app.command(Command::RefreshProfile(id));
            }
            Self::SetSubscriptionAutoRefresh(id, enabled) if app.page == Page::Profiles => {
                app.command(Command::SetSubscriptionAutoRefresh(id, enabled));
            }
            Self::ActivateProfile(id) if app.page == Page::Profiles && !app.running => {
                app.removing_profile = None;
                app.command(Command::ActivateProfile(id));
            }
            Self::AskRemoveProfile(id)
                if app.page == Page::Profiles
                    && !app.running
                    && !app.pending
                    && app.profiles.iter().any(|profile| profile.id == id) =>
            {
                app.removing_profile = Some(id)
            }
            Self::ConfirmRemoveProfile(id)
                if app.page == Page::Profiles
                    && !app.running
                    && app.removing_profile == Some(id) =>
            {
                app.removing_profile = None;
                app.command(Command::RemoveProfile(id));
            }
            Self::CancelRemoveProfile => app.removing_profile = None,
            Self::Start if app.profile.is_some() && !app.running => app.command(Command::Start),
            Self::Stop if app.running && !app.pending => {
                app.command(Command::Stop);
                #[cfg(target_os = "android")]
                if matches!(
                    app.vpn,
                    crate::model::AndroidVpn::Active | crate::model::AndroidVpn::Starting
                ) {
                    return HostAction::StopVpn;
                }
            }
            #[cfg(target_os = "android")]
            Self::AndroidVpn if !app.pending => {
                use crate::model::AndroidVpn;
                match app.vpn {
                    AndroidVpn::Active => return HostAction::StopVpn,
                    AndroidVpn::Off | AndroidVpn::Failed if app.vpn_mtu().is_some() => {
                        return HostAction::StartVpn;
                    }
                    _ => {}
                }
            }
            Self::Mode(mode @ 1..=3) if app.running => app.command(Command::Mode(mode)),
            Self::OpenGroup(group) => {
                if let Some(Ok(Detail::Groups(groups))) = app.detail_for(Query::Groups)
                    && groups.iter().any(|item| item.tag == group)
                {
                    app.proxy_group = Some(group);
                }
            }
            Self::Select { group, member } if app.running => {
                if let Some(Ok(Detail::Groups(groups))) = app.detail_for(Query::Groups)
                    && groups
                        .iter()
                        .any(|item| item.tag == group && item.proxies.contains(&member))
                {
                    app.command(Command::Select { group, member });
                }
            }
            Self::Probe { group, member } if app.running => {
                if let Some(Ok(Detail::Groups(groups))) = app.detail_for(Query::Groups)
                    && groups.iter().any(|item| {
                        item.tag == group
                            && item.selected == member
                            && item.proxies.contains(&member)
                    })
                {
                    app.command(Command::Probe { group, member });
                }
            }
            Self::Close(id) if app.running => app.command(Command::Close(id)),
            Self::CloseAll if app.running => app.command(Command::CloseAll),
            Self::ClearDns => app.command(Command::ClearDns),
            Self::Diagnose(request) => app.diagnose(request),
            Self::CancelDiagnostic => app.cancel_diagnostic(),
            Self::CopyExitV4 | Self::CopyExitV6 if app.page == Page::Overview => {
                let family = usize::from(matches!(self, Self::CopyExitV6));
                app.clipboard_address = app
                    .exit
                    .as_ref()
                    .and_then(|exit| exit.addresses[family].as_ref().map(|address| address.ip));
                if app.clipboard_address.is_some() {
                    return HostAction::CopyText;
                }
            }
            #[cfg(feature = "desktop")]
            Self::SystemProxy(enabled)
                if app.system_proxy_supported && (!enabled || app.running) =>
            {
                app.command(Command::SystemProxy(enabled))
            }
            #[cfg(feature = "desktop")]
            Self::Tunnel(enabled) if !enabled || app.running => {
                app.command(Command::Tunnel(enabled))
            }
            Self::Appearance(preference) => app.command(Command::Appearance(preference)),
            #[cfg(feature = "experimental-opengl")]
            Self::Renderer(renderer) if app.page == Page::About => {
                let mut layout = app.layout.clone();
                layout.renderer = renderer;
                app.command(Command::Layout(layout));
            }
            Self::NavigationMaterial(material) => {
                let mut layout = app.layout.clone();
                layout.navigation = material;
                app.command(Command::Layout(layout));
            }
            Self::NavigationBottom(enabled) => {
                let mut layout = app.layout.clone();
                layout.bottom_navigation = enabled;
                app.command(Command::Layout(layout));
            }
            Self::NavigationReset => {
                let mut layout = app.layout.clone();
                layout.navigation = NavigationMaterial::default();
                layout.bottom_navigation = false;
                app.command(Command::Layout(layout));
            }
            Self::ProxyOptions(options)
                if matches!(
                    app.page,
                    Page::BasicConfiguration
                        | Page::AdvancedConfiguration
                        | Page::DnsSettings
                        | Page::SnifferSettings
                ) =>
            {
                app.command(Command::ProxyOptions(options));
            }
            Self::ToggleDashboardSection(section) if !app.pending => {
                if let Some(layout) = &mut app.dashboard_draft {
                    if layout.hidden.contains(&section) {
                        layout.hidden.retain(|item| *item != section);
                    } else {
                        layout.hidden.push(section);
                    }
                }
            }
            Self::DashboardDensity(compact) if !app.pending => {
                if let Some(layout) = &mut app.dashboard_draft {
                    layout.compact = compact;
                }
            }
            Self::DashboardReset if !app.pending => {
                if let Some(layout) = &mut app.dashboard_draft {
                    layout.hidden.clear();
                    layout.compact = false;
                    app.error = None;
                }
            }
            Self::DashboardSave => app.save_dashboard(),
            Self::Dismiss => app.error = None,
            _ => {}
        }
        HostAction::None
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct Button {
    pub label: String,
    pub token: String,
    pub selected: bool,
    pub enabled: bool,
    action_kind: Discriminant<Action>,
}

impl Button {
    fn new(label: impl Into<String>, action: Action, selected: bool, enabled: bool) -> Self {
        Self {
            label: label.into(),
            token: nextjson::to_string(&action).expect("typed action is serializable"),
            selected,
            enabled,
            action_kind: discriminant(&action),
        }
    }

    pub(crate) fn has_action_kind(&self, action: Action) -> bool {
        self.action_kind == discriminant(&action)
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Tone {
    #[default]
    Normal,
    Primary,
    Error,
    Chart,
    Empty,
    Settings,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Card {
    pub id: String,
    pub title: String,
    pub lines: Vec<String>,
    pub buttons: Vec<Button>,
    pub tone: Tone,
}

pub struct TrafficLabels {
    pub title: &'static str,
    pub directions: [&'static str; 2],
    pub rates: [String; 2],
    pub totals: [String; 2],
    pub routes: [String; 2],
}

impl TrafficLabels {
    pub fn new(data: &ChartData) -> Self {
        let lang = data.language;
        let total = lang.get("Total", "总计");
        let [direct, proxy] = data.route_totals.map(byte_count);
        Self {
            title: lang.get("Traffic Statistics", "流量统计"),
            directions: [lang.get("Download", "下载"), lang.get("Upload", "上传")],
            rates: data.speed.map(|speed| format!("{}/s", byte_count(speed))),
            totals: data
                .totals
                .map(|bytes| format!("{total}: {}", byte_count(bytes))),
            routes: [
                format!("{}  {direct}", lang.get("Direct traffic", "直连流量")),
                format!("{}  {proxy}", lang.get("Proxy traffic", "代理流量")),
            ],
        }
    }
}

impl Card {
    fn new(id: impl Into<String>, title: impl Into<String>) -> Self {
        Self {
            id: id.into(),
            title: title.into(),
            lines: Vec::new(),
            buttons: Vec::new(),
            tone: Tone::Normal,
        }
    }

    fn line(mut self, line: impl Into<String>) -> Self {
        self.lines.push(line.into());
        self
    }

    fn tone(mut self, tone: Tone) -> Self {
        self.tone = tone;
        self
    }

    pub fn routing_mode_count(&self) -> usize {
        self.buttons
            .iter()
            .take_while(|button| button.has_action_kind(Action::Mode(0)))
            .count()
    }

    pub fn accessible_label(&self) -> String {
        let mut label = self.title.clone();
        for line in self.lines.iter().filter(|line| !line.is_empty()) {
            if !label.is_empty() {
                label.push_str(". ");
            }
            label.push_str(line);
        }
        label
    }
}

#[derive(Debug)]
pub struct Document {
    pub page: Page,
    pub backdrop: Option<Box<Document>>,
    pub title: &'static str,
    pub nav: Vec<Button>,
    pub back: Option<Button>,
    pub configure: Option<Button>,
    pub refresh: Option<Button>,
    pub footer: Vec<Button>,
    pub cards: Vec<Card>,
    pub traffic_layout: ChartLayout,
    pub palette: Colors,
    pub dark: bool,
    pub reduced_motion: bool,
    pub memory: [Option<u64>; 2],
    pub exit_coordinates: Option<crate::renderer::globe::Coordinates>,
    pub language: Language,
    pub layout: LayoutPreferences,
}

impl Document {
    pub fn selected_destination(&self) -> usize {
        self.nav
            .iter()
            .position(|button| button.selected)
            .unwrap_or(0)
    }

    pub fn same_layout(&self, other: &Self) -> bool {
        self.page == other.page
            && match (&self.backdrop, &other.backdrop) {
                (Some(before), Some(after)) => before.same_layout(after),
                (None, None) => true,
                _ => false,
            }
            && self.title == other.title
            && self.palette == other.palette
            && self.nav == other.nav
            && self.back == other.back
            && self.configure == other.configure
            && self.refresh == other.refresh
            && self.footer == other.footer
            && self.layout == other.layout
            && self.cards.len() == other.cards.len()
            && self.cards.iter().zip(&other.cards).all(|(before, after)| {
                if before.id != after.id || before.tone != after.tone {
                    return false;
                }
                match before.id.as_str() {
                    "chart" | "services" | "speed" => true,
                    "exit" => before.buttons[1..] == after.buttons[1..],
                    "quick" => before.buttons.len() == after.buttons.len(),
                    "engine" => {
                        before.title == after.title && before.lines.first() == after.lines.first()
                    }
                    _ => before == after,
                }
            })
    }

    pub fn new(app: &App, chart: &ChartData) -> Self {
        let mut document = Self::for_page(app, chart, app.page);
        if app.page.is_sheet()
            && let Some(parent) = app.parent
        {
            document.backdrop = Some(Box::new(Self::for_page(app, chart, parent)));
        }
        document
    }

    fn for_page(app: &App, chart: &ChartData, page: Page) -> Self {
        let memory = if page == Page::Overview {
            crate::memory::sample()
        } else {
            [None; 2]
        };
        let mut cards = match page {
            Page::Overview => overview(app, chart, memory),
            Page::Profiles => profiles(app),
            Page::Proxies => proxies(app),
            Page::Activity | Page::Rules | Page::Logs => activity(app),
            Page::Settings => settings(app),
            Page::DashboardLayout => dashboard_layout(app),
            Page::ProfileImport => profile_import(app),
            Page::BasicConfiguration
            | Page::AdvancedConfiguration
            | Page::DnsSettings
            | Page::SnifferSettings => proxy_configuration(app),
            Page::NavigationAppearance => navigation_appearance(app),
            Page::ThemeMode => theme_mode(app),
            Page::NetworkSettings => network_settings(app),
            Page::About => about(app),
        };
        if page == Page::Overview {
            cards.retain(|card| {
                !app.layout
                    .hidden
                    .iter()
                    .any(|section| card.id == section.card_id())
            });
        }
        if let Some(error) = &app.error
            && page == app.page
        {
            let mut card = Card::new("error", "").line(error).tone(Tone::Error);
            card.buttons.push(Button::new(
                app.language.get("Dismiss", "关闭"),
                Action::Dismiss,
                false,
                true,
            ));
            cards.insert(0, card);
        }
        Self {
            page,
            backdrop: None,
            title: page.label(app.language),
            nav: Page::ALL
                .iter()
                .filter(|_| !page.is_sheet())
                .map(|&page| {
                    Button::new(
                        page.label(app.language),
                        Action::Navigate(page),
                        page == app.parent.unwrap_or(app.page),
                        true,
                    )
                })
                .collect(),
            back: app.parent.filter(|_| page == app.page).map(|parent| {
                Button::new(
                    app.language.get("Back", "返回"),
                    Action::Navigate(parent),
                    false,
                    page != Page::DashboardLayout || !app.pending,
                )
            }),
            configure: (page == Page::Overview).then(|| {
                Button::new(
                    Page::DashboardLayout.label(app.language),
                    Action::Navigate(Page::DashboardLayout),
                    false,
                    !app.pending,
                )
            }),
            refresh: match page {
                Page::NavigationAppearance => Some(Button::new(
                    app.language.get("Reset", "重置"),
                    Action::NavigationReset,
                    false,
                    !app.pending,
                )),
                Page::Overview | Page::Proxies | Page::Activity | Page::Rules | Page::Logs => {
                    Some(Button::new(
                        app.language.get("Refresh", "刷新"),
                        Action::Refresh,
                        false,
                        !app.pending,
                    ))
                }
                _ => None,
            },
            footer: match page {
                Page::DashboardLayout => dashboard_controls(app),
                Page::Profiles => vec![Button::new(
                    Page::ProfileImport.label(app.language),
                    Action::Navigate(Page::ProfileImport),
                    false,
                    !app.pending && !app.running,
                )],
                _ => Vec::new(),
            },
            cards,
            traffic_layout: TRAFFIC_LAYOUT,
            palette: Colors::new(chart.dark),
            dark: chart.dark,
            reduced_motion: chart.reduced,
            memory,
            exit_coordinates: app
                .exit
                .as_ref()
                .and_then(crate::diagnostics::ExitLookup::location)
                .and_then(crate::diagnostics::Exit::coordinates),
            language: app.language,
            layout: app.layout.clone(),
        }
    }
}

pub fn memory_labels(lang: Language) -> [&'static str; 2] {
    [
        lang.get("Rust heap", "Rust 堆内存"),
        lang.get("App memory ≈", "应用内存 ≈"),
    ]
}

pub fn memory_value(bytes: Option<u64>) -> String {
    bytes.map_or_else(
        || "—".into(),
        |bytes| format!("{:.1} MB", bytes as f64 / 1_000_000.0),
    )
}

fn overview(app: &App, data: &ChartData, memory: [Option<u64>; 2]) -> Vec<Card> {
    let lang = app.language;
    let status = if app.pending {
        lang.get("Working…", "处理中…")
    } else if app.running {
        lang.get("Running", "运行中")
    } else {
        lang.get("Stopped", "已停止")
    };
    let caption = app
        .profile
        .as_ref()
        .map(|profile| profile.name.as_str())
        .unwrap_or_else(|| lang.get("Add a profile to get started", "添加配置后即可开始使用"));
    let (label, action) = match (app.running, app.profile.is_some()) {
        (true, _) => (lang.get("Stop proxy", "停止代理"), Action::Stop),
        (false, true) => (lang.get("Start proxy", "启动代理"), Action::Start),
        (false, false) if !app.profiles.is_empty() => (
            lang.get("Select profile", "选择配置"),
            Action::Navigate(Page::Profiles),
        ),
        (false, false) => (
            lang.get("Add Profile", "添加配置"),
            Action::Navigate(Page::Profiles),
        ),
    };
    let mut engine = Card::new("engine", lang.get("Corduit engine", "Corduit 内核"))
        .tone(Tone::Primary)
        .line(status)
        .line(caption);
    engine.lines.extend(
        memory_labels(lang)
            .into_iter()
            .zip(memory)
            .map(|(label, bytes)| format!("{label} {}", memory_value(bytes))),
    );
    engine
        .buttons
        .push(Button::new(label, action, true, !app.pending));

    let traffic = TrafficLabels::new(data);
    let mut chart = Card::new("chart", traffic.title).tone(Tone::Chart);
    chart.lines.extend((0..2).map(|index| {
        format!(
            "{}  {} · {}",
            traffic.directions[index], traffic.rates[index], traffic.totals[index]
        )
    }));
    chart.lines.extend(traffic.routes);
    let mut quick = Card::new("quick", lang.get("Quick Actions", "快捷操作"));
    let modes = [
        (3, lang.get("Rule", "规则")),
        (1, lang.get("Global", "全局")),
        (2, lang.get("Direct Mode", "直连模式")),
    ];
    let mode_count = if cfg!(feature = "desktop") || app.mode == Some(2) {
        3
    } else {
        2
    };
    for (mode, label) in modes.into_iter().take(mode_count) {
        quick.buttons.push(Button::new(
            label,
            Action::Mode(mode),
            app.mode.unwrap_or(3) == mode,
            app.running && !app.pending,
        ));
    }
    quick.buttons.push(Button::new(
        lang.get("Rule diagnostics", "规则诊断"),
        Action::Rules,
        false,
        true,
    ));
    #[cfg(feature = "desktop")]
    if app.system_proxy_supported {
        quick.buttons.push(system_proxy_button(
            app,
            lang.get("System proxy", "系统代理"),
        ));
    }
    #[cfg(feature = "desktop")]
    if crate::engine::Tunnel::SUPPORTED {
        quick.buttons.push(tunnel_button(app));
    }
    #[cfg(target_os = "android")]
    quick.buttons.push(android_vpn_button(app));
    quick.lines.push(if let Some(traffic) = &app.traffic {
        format!(
            "{} {}",
            traffic.connection_count,
            lang.get("connections", "条连接")
        )
    } else if app.running {
        lang.get("Local proxy active", "本地代理运行中").into()
    } else {
        lang.get("Local proxy stopped", "本地代理已停止").into()
    });
    vec![engine, quick, services(app), chart, exit(app), speed(app)]
}

#[cfg(target_os = "android")]
fn android_vpn_button(app: &App) -> Button {
    use crate::model::AndroidVpn;

    let lang = app.language;
    let label = match app.vpn {
        AndroidVpn::Starting => lang.get("Starting VPN…", "正在启动 VPN…"),
        AndroidVpn::Stopping => lang.get("Stopping VPN…", "正在停止 VPN…"),
        _ => lang.get("VPN proxy", "VPN 代理"),
    };
    let available = match app.vpn {
        AndroidVpn::Active => true,
        AndroidVpn::Off | AndroidVpn::Failed => app.vpn_mtu().is_some(),
        AndroidVpn::Starting | AndroidVpn::Stopping => false,
    };
    Button::new(
        label,
        Action::AndroidVpn,
        app.vpn == AndroidVpn::Active,
        available && !app.pending,
    )
}

#[cfg(feature = "desktop")]
fn tunnel_button(app: &App) -> Button {
    use crate::engine::Tunnel;

    let label = if app.tunnel == Tunnel::NeedsCleanup {
        app.language.get("Disconnect TUN", "断开 TUN")
    } else {
        app.language.get("TUN Mode", "TUN 模式")
    };
    let attached = app.tunnel != Tunnel::Off;
    Button::new(
        label,
        Action::Tunnel(!attached),
        app.tunnel == Tunnel::Active,
        !app.pending && (attached || app.running),
    )
}

fn diagnostic_button(app: &App, request: Request, label: &str, enabled: bool) -> Button {
    let active = app.diagnostic == Some(request);
    let (label, action, enabled) = if active {
        (
            app.language.get("Cancel test", "取消测试"),
            Action::CancelDiagnostic,
            !app.diagnostic_cancelled,
        )
    } else {
        (
            label,
            Action::Diagnose(request),
            enabled && !app.pending && app.diagnostic.is_none(),
        )
    };
    Button::new(label, action, false, enabled)
}

fn services(app: &App) -> Card {
    let lang = app.language;
    let raw = app.services.as_ref();
    let through_proxy = raw.map_or(app.running, |(proxy, _)| *proxy);
    let mut card =
        Card::new("services", lang.get("Service Status", "服务状态")).line(if through_proxy {
            lang.get("Local proxy", "本地代理")
        } else {
            lang.get("Direct connection", "直连")
        });
    let measuring = app.diagnostic == Some(Request::Services);
    for (index, service) in SERVICES.iter().enumerate() {
        let result = if measuring {
            "…".into()
        } else if let Some((_, values)) = raw {
            values[index].map_or_else(
                || lang.get("Failed", "失败").into(),
                |value| {
                    if (200..400).contains(&value.status) {
                        format!("{} ms", value.latency_ms)
                    } else {
                        format!("HTTP {}", value.status)
                    }
                },
            )
        } else {
            "—".into()
        };
        card.lines.push(format!("{} · {result}", service.name));
    }
    card.buttons.push(diagnostic_button(
        app,
        Request::Services,
        lang.get("Check services", "检测服务"),
        true,
    ));
    card
}

fn exit(app: &App) -> Card {
    let lang = app.language;
    let current = app
        .exit
        .as_ref()
        .and_then(crate::diagnostics::ExitLookup::location);
    let place = current
        .map(|exit| {
            [exit.city.as_deref(), exit.country.as_deref()]
                .into_iter()
                .flatten()
                .collect::<Vec<_>>()
                .join(", ")
        })
        .filter(|place| !place.is_empty())
        .unwrap_or_else(|| lang.get("Location unavailable", "暂无位置信息").into());
    let status = if app.diagnostic == Some(Request::Exit) {
        lang.get("Checking exit addresses…", "正在检测出口地址…")
    } else if app.exit_lookup_failed {
        if app.exit.is_some() {
            lang.get("Lookup failed · last result", "检测失败 · 上次结果")
        } else {
            lang.get("Lookup failed", "出口检测失败")
        }
    } else {
        app.exit.as_ref().map_or_else(
            || lang.get("No lookup yet", "尚未检测"),
            |exit| {
                if exit.via_proxy {
                    lang.get("Last check via local proxy", "上次经本地代理检测")
                } else {
                    lang.get("Last direct check", "上次直连检测")
                }
            },
        )
    };
    let mut card = Card::new("exit", lang.get("Exit IP assessment", "出口 IP 评估"))
        .line(place)
        .line(status);
    card.buttons.push(diagnostic_button(
        app,
        Request::Exit,
        lang.get("Refresh exit IP", "刷新出口 IP"),
        true,
    ));
    for (index, (family, copy)) in [("IPv4", Action::CopyExitV4), ("IPv6", Action::CopyExitV6)]
        .into_iter()
        .enumerate()
    {
        let address = app
            .exit
            .as_ref()
            .and_then(|exit| exit.addresses[index].as_ref());
        let value = address.map_or_else(
            || {
                if app.exit.is_some() {
                    lang.get("Unavailable", "不可用").into()
                } else {
                    "—".into()
                }
            },
            |exit| exit.ip.to_string(),
        );
        card.lines.push(format!("{family} · {value}"));
        if address.is_some() {
            let label = if index == 0 {
                lang.get("Copy IPv4 address", "复制 IPv4 地址")
            } else {
                lang.get("Copy IPv6 address", "复制 IPv6 地址")
            };
            card.buttons.push(Button::new(label, copy, false, true));
        }
    }
    let provider = current
        .and_then(|exit| exit.organization.as_deref())
        .unwrap_or("—");
    let asn = current
        .and_then(|exit| exit.asn)
        .map_or_else(|| "—".into(), |asn| format!("AS{asn}"));
    card.lines.push(format!(
        "{} · {provider}",
        lang.get("Network provider", "网络运营商")
    ));
    card.lines.push(format!("ASN · {asn}"));
    card
}

fn speed(app: &App) -> Card {
    let lang = app.language;
    let result = app.speed.as_ref();
    let mut card = Card::new("speed", lang.get("Network speed test", "网络测速"));
    card.lines.extend(
        [
            result.map(|speed| speed.download_mbps),
            result.map(|speed| speed.upload_mbps),
        ]
        .into_iter()
        .map(|reading| reading.map_or_else(|| "— Mbps".into(), |value| format!("{value:.1} Mbps"))),
    );
    let delay = result.map_or_else(|| "—".into(), |speed| format!("{:.1} ms", speed.latency_ms));
    card.lines.push(format!(
        "{}  {delay}",
        lang.get("HTTPS latency", "HTTPS 延迟")
    ));
    card.lines.push(format!(
        "{} · {}",
        lang.get("Test server", "测试服务器"),
        result.map_or("Cloudflare", |speed| &speed.server_operator)
    ));
    if let Some(result) = result {
        card.lines.push(
            result
                .tag
                .clone()
                .unwrap_or_else(|| lang.get("Direct connection", "直连").into()),
        );
    }
    card.buttons.extend([
        diagnostic_button(
            app,
            Request::SpeedDirect,
            lang.get("Test direct", "测试直连"),
            true,
        ),
        diagnostic_button(
            app,
            Request::SpeedProxy,
            lang.get("Test proxy", "测试代理"),
            app.running,
        ),
    ]);
    card
}

fn profiles(app: &App) -> Vec<Card> {
    let lang = app.language;
    let mut cards = Vec::new();
    if app.profiles.is_empty() {
        cards.push(
            Card::new("profiles-empty", lang.get("No profiles", "暂无配置"))
                .line(lang.get(
                    "Tap + to add a configuration profile",
                    "点击 + 添加配置文件",
                ))
                .tone(Tone::Empty),
        );
    }
    if app.running {
        cards.push(Card::new("profiles-locked", "").line(lang.get(
            "Stop the proxy to edit or switch profiles.",
            "停止代理后可编辑或切换配置。",
        )));
    }
    for profile in app.profiles.iter().rev() {
        let selected = app.selected_profile == Some(profile.id);
        let mut card = Card::new(format!("profile/{}", profile.id), &profile.name)
            .line(byte_count(profile.bytes as u64));
        if selected {
            card.tone = Tone::Primary;
            if let Some(active) = &app.profile {
                card.lines.extend(
                    active
                        .listeners
                        .iter()
                        .map(|listener| format!("{}  {}", listener.protocol, listener.address)),
                );
            }
        }
        if app.removing_profile == Some(profile.id) {
            card.lines.push(
                lang.get("Remove this saved profile?", "删除此配置？")
                    .into(),
            );
            card.buttons.extend([
                Button::new(
                    lang.get("Remove profile", "删除配置"),
                    Action::ConfirmRemoveProfile(profile.id),
                    false,
                    !app.pending,
                ),
                Button::new(
                    lang.get("Cancel", "取消"),
                    Action::CancelRemoveProfile,
                    false,
                    true,
                ),
            ]);
        } else {
            card.buttons.extend([
                Button::new(
                    if selected {
                        lang.get("Active profile", "当前配置")
                    } else {
                        lang.get("Use profile", "使用配置")
                    },
                    Action::ActivateProfile(profile.id),
                    selected,
                    !selected && !app.pending && !app.running,
                ),
                Button::new(
                    lang.get("Remove", "删除"),
                    Action::AskRemoveProfile(profile.id),
                    false,
                    !app.pending && !app.running,
                ),
            ]);
            if profile.subscription() {
                card.buttons.extend([
                    Button::new(
                        lang.get("Refresh subscription", "刷新订阅"),
                        Action::RefreshProfile(profile.id),
                        false,
                        !app.pending && !app.running,
                    ),
                    Button::new(
                        if profile.auto_refresh {
                            lang.get("Turn off auto-refresh", "关闭自动刷新")
                        } else {
                            lang.get("Turn on auto-refresh", "开启自动刷新")
                        },
                        Action::SetSubscriptionAutoRefresh(profile.id, !profile.auto_refresh),
                        profile.auto_refresh,
                        !app.pending,
                    ),
                ]);
            }
        }
        cards.push(card);
    }
    cards
}

fn profile_import(app: &App) -> Vec<Card> {
    let lang = app.language;
    if let Some(candidate) = &app.qr_candidate {
        let mut review = Card::new("qr-review", lang.get("Review QR code", "确认二维码"));
        review.lines.push(
            candidate
                .host
                .as_deref()
                .unwrap_or_else(|| lang.get("Configuration from QR code", "二维码中的配置"))
                .into(),
        );
        review.buttons.push(Button::new(
            lang.get("Import", "导入"),
            Action::AcceptQr,
            true,
            !app.pending,
        ));
        return vec![review];
    }
    let mut card = Card::new("profile-import", "");
    card.buttons.extend(
        [
            (
                lang.get("Import from URL", "从网址导入"),
                Action::ImportSubscription,
            ),
            (lang.get("Import File", "导入文件"), Action::Import),
            (
                lang.get("Import from Clipboard", "从剪贴板导入"),
                Action::ImportClipboard,
            ),
            (
                lang.get("Import QR image", "导入二维码图片"),
                Action::ImportQrImage,
            ),
        ]
        .map(|(label, action)| Button::new(label, action, false, !app.pending && !app.running)),
    );
    #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
    card.buttons.push(Button::new(
        lang.get("Scan QR code", "扫描二维码"),
        Action::ScanQr,
        false,
        !app.pending && !app.running,
    ));
    vec![card]
}

fn proxies(app: &App) -> Vec<Card> {
    let lang = app.language;
    let no_proxies = || {
        let mut card = Card::new(
            "proxies-empty",
            lang.get("No proxies available", "暂无可用代理"),
        )
        .line(lang.get("Select a profile to begin", "请选择配置后开始"))
        .tone(Tone::Empty);
        card.buttons.push(Button::new(
            Page::Profiles.label(lang),
            Action::Navigate(Page::Profiles),
            false,
            true,
        ));
        vec![card]
    };
    if !app.running {
        if app.profile.is_none() {
            return no_proxies();
        }
        return vec![
            Card::new("proxy-stopped", lang.get("Proxy is stopped", "代理已停止"))
                .line(lang.get(
                    "Start the local proxy to manage its policy groups.",
                    "启动本地代理后即可管理策略组。",
                ))
                .tone(Tone::Empty),
        ];
    }
    match app.detail_for(Query::Groups) {
        Some(Ok(Detail::Groups(groups))) if groups.is_empty() => no_proxies(),
        Some(Ok(Detail::Groups(groups))) => {
            let group = app
                .proxy_group
                .as_ref()
                .and_then(|tag| groups.iter().find(|group| &group.tag == tag))
                .unwrap_or(&groups[0]);
            let mut selector = Card::new("proxy-groups", "");
            selector.buttons.extend(groups.iter().map(|item| {
                Button::new(
                    &item.tag,
                    Action::OpenGroup(item.tag.clone()),
                    item.tag == group.tag,
                    true,
                )
            }));
            let mut controls =
                Card::new(format!("group/{}", group.tag), &group.tag).line(&group.group_type);
            if group.proxies.contains(&group.selected) {
                controls.buttons.push(Button::new(
                    lang.get("Test selected", "测试所选节点"),
                    Action::Probe {
                        group: group.tag.clone(),
                        member: group.selected.clone(),
                    },
                    false,
                    !app.pending,
                ));
            }
            if let Some((tag, member, latency)) = &app.probe
                && tag == &group.tag
                && member == &group.selected
            {
                controls.lines.push(latency.map_or_else(
                    || lang.get("Latency test failed", "延迟测试失败").into(),
                    |ms| format!("{member} · {ms} ms"),
                ));
            }
            let mut members = Card::new("proxy-members", lang.get("Nodes", "节点"));
            members.buttons.extend(group.proxies.iter().map(|member| {
                Button::new(
                    member,
                    Action::Select {
                        group: group.tag.clone(),
                        member: member.clone(),
                    },
                    member == &group.selected,
                    !app.pending,
                )
            }));
            vec![selector, controls, members]
        }
        Some(Err(error)) => vec![
            Card::new("diagnostics-error", "")
                .line(error)
                .tone(Tone::Error),
        ],
        _ => vec![loading(lang)],
    }
}

fn activity(app: &App) -> Vec<Card> {
    let lang = app.language;
    let query = app.query();
    let mut cards = Vec::new();
    if app.page == Page::Activity {
        let mut tabs = Card::new("tabs", "");
        for (tab, label) in [
            (Query::Connections(0), lang.get("Connections", "连接")),
            (Query::Dns(0), lang.get("DNS queries", "DNS 查询")),
        ] {
            tabs.buttons.push(Button::new(
                label,
                Action::Activity(tab),
                discriminant(&query) == discriminant(&tab),
                true,
            ));
        }
        cards.push(tabs);
    }
    if matches!(query, Query::Connections(_)) && !app.running {
        cards.push(
            Card::new(
                "requests-stopped",
                lang.get("Service Not Running", "服务未运行"),
            )
            .line(lang.get(
                "Start the service to view active connections",
                "启动服务后即可查看活动连接",
            ))
            .tone(Tone::Empty),
        );
        return cards;
    }
    match app.detail_for(query) {
        Some(Ok(Detail::Connections(window))) if window.total == 0 => {
            cards.push(
                Card::new(
                    "requests-empty",
                    lang.get("No active connections", "暂无活动连接"),
                )
                .line(lang.get(
                    "Connections appear when traffic starts.",
                    "产生网络流量后将在这里显示连接。",
                ))
                .tone(Tone::Empty),
            );
        }
        Some(Ok(Detail::Connections(window))) => {
            let mut controls = pagination(
                lang,
                window.offset,
                window.total,
                DIAGNOSTIC_PAGE_SIZE,
                Query::Connections,
            );
            if window.total != 0 {
                controls.buttons.push(Button::new(
                    lang.get("Close all connections", "关闭全部连接"),
                    Action::CloseAll,
                    false,
                    !app.pending && app.running,
                ));
            }
            cards.push(controls);
            cards.extend(window.rows.iter().map(|row| {
                let host = if row.host.is_empty() {
                    row.destination_ip.as_deref().unwrap_or("—")
                } else {
                    &row.host
                };
                let mut card = Card::new(
                    format!("connection/{}", row.id),
                    format!("{host}:{}", row.destination_port),
                )
                .line(format!(
                    "{} · {} · ↓ {}  ↑ {}",
                    row.outbound_tag,
                    row.network,
                    byte_count(row.download_bytes),
                    byte_count(row.upload_bytes)
                ));
                card.buttons.push(Button::new(
                    lang.get("Close connection", "关闭连接"),
                    Action::Close(row.id.clone()),
                    false,
                    !app.pending && app.running,
                ));
                card
            }));
        }
        Some(Ok(Detail::Rules(window))) => {
            cards.push(pagination(
                lang,
                window.offset,
                window.total,
                RULE_PAGE,
                Query::Rules,
            ));
            cards.extend(window.rules.iter().enumerate().map(|(i, row)| {
                Card::new(
                    format!("rule/{}/{i}", window.offset),
                    format!("{} {}", row.rule_type, row.payload),
                )
                .line(format!(
                    "{} · {} {}",
                    row.outbound,
                    row.matched_count,
                    lang.get("matches", "次命中")
                ))
            }));
        }
        Some(Ok(Detail::Logs(window))) => {
            cards.push(pagination(
                lang,
                window.offset,
                window.total,
                DIAGNOSTIC_PAGE_SIZE,
                Query::Logs,
            ));
            cards.extend(
                window.lines.iter().rev().enumerate().map(|(i, line)| {
                    Card::new(format!("log/{}/{i}", window.offset), "").line(line)
                }),
            );
        }
        Some(Ok(Detail::Dns(window))) => {
            let mut page = pagination(
                lang,
                window.offset,
                window.matched,
                DIAGNOSTIC_PAGE_SIZE,
                Query::Dns,
            );
            if window.total > 0 {
                page.buttons.push(Button::new(
                    lang.get("Clear history", "清除历史"),
                    Action::ClearDns,
                    false,
                    !app.pending,
                ));
            }
            cards.push(page);
            cards.extend(window.events.iter().map(|event| {
                let mut card = Card::new(
                    format!("dns/{}", event.id),
                    format!("{} · {}", event.domain, event.query_type),
                )
                .line(format!(
                    "{} · {} · {:.1} ms",
                    event.outcome,
                    event.path,
                    event.elapsed_us as f64 / 1000.0
                ));
                if !event.answers.is_empty() {
                    card.lines.push(event.answers.join(" · "));
                }
                card
            }));
        }
        Some(Err(error)) => cards.push(
            Card::new("diagnostics-error", "")
                .line(error)
                .tone(Tone::Error),
        ),
        _ => cards.push(loading(lang)),
    }
    cards
}

fn pagination(
    lang: Language,
    offset: u32,
    total: u32,
    size: u32,
    query: impl Fn(u32) -> Query,
) -> Card {
    if total == 0 {
        return Card::new("pagination", "").line(lang.get("No entries", "暂无记录"));
    }
    let end = offset.saturating_add(size).min(total);
    let mut card =
        Card::new("pagination", "").line(format!("{}–{} / {total}", offset.saturating_add(1), end));
    if total > size {
        card.buttons.push(Button::new(
            lang.get("Previous", "上一页"),
            Action::Activity(query(offset.saturating_sub(size))),
            false,
            offset > 0,
        ));
        card.buttons.push(Button::new(
            lang.get("Next", "下一页"),
            Action::Activity(query(end)),
            false,
            end < total,
        ));
    }
    card
}

fn loading(lang: Language) -> Card {
    Card::new("loading", "").line(lang.get("Loading…", "正在载入…"))
}

fn settings(app: &App) -> Vec<Card> {
    let lang = app.language;
    let section = |id, title, entries: &[(Page, &str)]| {
        let mut card = Card::new(id, title).tone(Tone::Settings);
        for &(page, subtitle) in entries {
            let label = if page == Page::Logs {
                lang.get("View Logs", "查看日志")
            } else {
                page.label(lang)
            };
            card.buttons
                .push(Button::new(label, Action::Navigate(page), false, true));
            card.lines.push(subtitle.into());
        }
        card
    };
    let appearance = section(
        "settings-appearance",
        lang.get("Appearance", "外观"),
        &[
            (Page::ThemeMode, app.appearance.label(lang)),
            (
                Page::NavigationAppearance,
                app.layout.navigation.label(lang),
            ),
        ],
    );
    let network = section(
        "settings-network",
        lang.get("Network", "网络"),
        &[(
            Page::NetworkSettings,
            lang.get("Local listeners and network capture", "本地监听与网络接管"),
        )],
    );
    let configuration = section(
        "settings-configuration",
        lang.get("Configuration", "配置"),
        &[
            (
                Page::BasicConfiguration,
                lang.get("IPv6 and log level", "IPv6 与日志级别"),
            ),
            (
                Page::AdvancedConfiguration,
                lang.get("Concurrent TCP connections", "TCP 并发连接"),
            ),
            (
                Page::DnsSettings,
                lang.get("Local resolver and Fake-IP", "本地解析与 Fake-IP"),
            ),
            (Page::SnifferSettings, "HTTP · TLS · QUIC"),
        ],
    );
    let service = section(
        "settings-service",
        lang.get("Service", "服务"),
        &[
            (
                Page::Rules,
                lang.get("Inspect rules and matches", "查看规则与命中记录"),
            ),
            (
                Page::Logs,
                lang.get(
                    "View runtime logs and debug information",
                    "查看运行日志与调试信息",
                ),
            ),
        ],
    );
    let about = section(
        "settings-about",
        lang.get("About", "关于"),
        &[(
            Page::About,
            concat!("ArcadiaPro ", env!("CARGO_PKG_VERSION")),
        )],
    );
    vec![appearance, configuration, network, service, about]
}

fn proxy_configuration(app: &App) -> Vec<Card> {
    let lang = app.language;
    let options = app.proxy_options;
    let profile = lang.get("Use profile setting", "使用配置文件设置");
    let choices = [
        (None, profile),
        (Some(true), lang.get("Enabled", "开启")),
        (Some(false), lang.get("Disabled", "关闭")),
    ];
    let mut cards = match app.page {
        Page::BasicConfiguration => vec![
            proxy_choice(
                app,
                "ipv6",
                "IPv6",
                options.ipv6,
                &choices,
                |options, value| options.ipv6 = value,
            ),
            proxy_choice(
                app,
                "log-level",
                lang.get("Log Level", "日志级别"),
                options.log_level,
                &[
                    (None, profile),
                    (Some(LogLevel::Debug), lang.get("Debug", "调试")),
                    (Some(LogLevel::Info), lang.get("Info", "信息")),
                    (Some(LogLevel::Warning), lang.get("Warning", "警告")),
                    (Some(LogLevel::Error), lang.get("Error", "错误")),
                    (Some(LogLevel::Silent), lang.get("Silent", "静默")),
                ],
                |options, value| options.log_level = value,
            ),
        ],
        Page::AdvancedConfiguration => vec![proxy_choice(
            app,
            "tcp-concurrent",
            lang.get("Concurrent TCP connections", "TCP 并发连接"),
            options.tcp_concurrent,
            &choices,
            |options, value| options.tcp_concurrent = value,
        )],
        Page::DnsSettings => vec![
            proxy_choice(
                app,
                "dns-server",
                lang.get("Local DNS resolver", "本地 DNS 解析"),
                options.dns_enabled,
                &choices,
                |options, value| options.dns_enabled = value,
            ),
            proxy_choice(
                app,
                "dns-mode",
                lang.get("Resolution mode", "解析模式"),
                options.dns_mode,
                &[
                    (None, profile),
                    (Some(DnsMode::Normal), lang.get("Real IP", "真实 IP")),
                    (Some(DnsMode::FakeIp), "Fake-IP"),
                ],
                |options, value| options.dns_mode = value,
            ),
        ],
        Page::SnifferSettings => vec![proxy_choice(
            app,
            "sniffer",
            lang.get("Traffic sniffing", "流量嗅探"),
            options.sniffer_enabled,
            &choices,
            |options, value| options.sniffer_enabled = value,
        )],
        _ => unreachable!(),
    };
    if app.running {
        cards.insert(
            0,
            Card::new("options-restart", "").line(lang.get(
                "Changes apply on the next proxy start.",
                "更改将在下次启动代理时生效。",
            )),
        );
    }
    cards
}

fn proxy_choice<T: Copy + Eq>(
    app: &App,
    id: &str,
    title: &str,
    current: Option<T>,
    choices: &[(Option<T>, &str)],
    update: impl Fn(&mut LocalOptions, Option<T>),
) -> Card {
    let mut card = Card::new(id, title).tone(Tone::Settings);
    for &(value, label) in choices {
        let mut options = app.proxy_options;
        update(&mut options, value);
        card.buttons.push(Button::new(
            label,
            Action::ProxyOptions(options),
            current == value,
            !app.pending,
        ));
        card.lines.push(String::new());
    }
    card
}

fn theme_mode(app: &App) -> Vec<Card> {
    let mut choices = Card::new("theme-options", "").tone(Tone::Settings);
    for preference in Preference::ALL {
        choices.buttons.push(Button::new(
            preference.label(app.language),
            Action::Appearance(preference),
            preference == app.appearance,
            !app.pending,
        ));
        choices.lines.push(String::new());
    }
    vec![choices]
}

fn navigation_appearance(app: &App) -> Vec<Card> {
    let lang = app.language;
    let mut navigation = Card::new(
        "navigation-options",
        lang.get("Navigation style", "导航样式"),
    )
    .tone(Tone::Settings);
    for material in NavigationMaterial::ALL {
        navigation.buttons.push(Button::new(
            material.label(lang),
            Action::NavigationMaterial(material),
            app.layout.navigation == material,
            !app.pending,
        ));
        navigation.lines.push(String::new());
    }
    let mut placement = Card::new("navigation-placement", "")
        .tone(Tone::Settings)
        .line("");
    placement.buttons.push(Button::new(
        lang.get("Bottom navigation on wide screens", "宽屏使用底部导航"),
        Action::NavigationBottom(!app.layout.bottom_navigation),
        app.layout.bottom_navigation,
        !app.pending,
    ));
    vec![navigation, placement]
}

fn about(app: &App) -> Vec<Card> {
    let lang = app.language;
    #[cfg(feature = "desktop")]
    let backend = app.renderer_description.as_str();
    #[cfg(not(feature = "desktop"))]
    let backend = if cfg!(target_os = "ios") {
        "Vulkan · MoltenVK"
    } else {
        "Vulkan"
    };
    let graphics = Card::new("graphics", lang.get("Graphics", "图形")).line(backend);
    #[cfg(feature = "experimental-opengl")]
    let graphics = {
        let mut graphics = graphics.line(lang.get(
            "Renderer changes apply on restart.",
            "渲染后端设置在重启后生效。",
        ));
        graphics
            .buttons
            .extend(RendererPreference::ALL.map(|renderer| {
                Button::new(
                    renderer.label(lang),
                    Action::Renderer(renderer),
                    app.layout.renderer == renderer,
                    !app.pending,
                )
            }));
        graphics
    };
    vec![
        Card::new("version", "ArcadiaPro").line(env!("CARGO_PKG_VERSION")),
        graphics,
    ]
}

fn network_settings(app: &App) -> Vec<Card> {
    let lang = app.language;
    let mut listeners = Card::new("local-listeners", lang.get("Local listeners", "本地监听"));
    if let Some(profile) = app.live_profile.as_ref().or(app.profile.as_ref()) {
        listeners.lines.extend(
            profile
                .listeners
                .iter()
                .map(|listener| format!("{}  {}", listener.protocol, listener.address)),
        );
    } else {
        listeners.lines.push(
            lang.get("Select a profile to begin", "请选择配置后开始")
                .into(),
        );
    }
    let mut cards = Vec::new();
    cards.push(listeners);
    #[cfg(feature = "desktop")]
    if app.system_proxy_supported {
        let active = app.system_proxy;
        let mut system = Card::new("system-proxy", lang.get("System proxy", "系统代理"));
        system.buttons.push(system_proxy_button(
            app,
            if active {
                lang.get("Restore system proxy settings", "恢复系统代理设置")
            } else {
                lang.get(
                    "Use ArcadiaPro as system proxy",
                    "使用 ArcadiaPro 作为系统代理",
                )
            },
        ));
        cards.push(system);
    }
    #[cfg(feature = "desktop")]
    if crate::engine::Tunnel::SUPPORTED {
        let mut tunnel = Card::new("tun", lang.get("Network capture", "网络接管"));
        tunnel.buttons.push(tunnel_button(app));
        cards.push(tunnel);
    }
    #[cfg(target_os = "android")]
    {
        let mut tunnel = Card::new("tun", lang.get("Network capture", "网络接管"));
        tunnel.buttons.push(android_vpn_button(app));
        cards.push(tunnel);
    }
    cards
}

#[cfg(feature = "desktop")]
fn system_proxy_button(app: &App, label: &str) -> Button {
    let local_http = app
        .live_profile
        .as_ref()
        .and_then(crate::engine::http_listener);
    Button::new(
        label,
        Action::SystemProxy(!app.system_proxy),
        app.system_proxy,
        !app.pending && (app.system_proxy || local_http.is_some()),
    )
}

fn dashboard_layout(app: &App) -> Vec<Card> {
    let lang = app.language;
    let layout = app.dashboard_draft.as_ref().unwrap_or(&app.layout);
    let mut density = Card::new("density", lang.get("Spacing", "内容间距"));
    density.buttons.extend([false, true].map(|compact| {
        Button::new(
            if compact {
                lang.get("Compact", "紧凑")
            } else {
                lang.get("Comfortable", "舒展")
            },
            Action::DashboardDensity(compact),
            layout.compact == compact,
            !app.pending,
        )
    }));
    let mut sections = Card::new("dashboard-sections", "");
    sections.buttons.push(Button::new(
        lang.get("Connection", "连接状态"),
        Action::Dismiss,
        true,
        false,
    ));
    sections
        .buttons
        .extend(DashboardSection::ALL.map(|section| {
            Button::new(
                section.label(lang),
                Action::ToggleDashboardSection(section),
                !layout.hidden.contains(&section),
                !app.pending,
            )
        }));
    vec![density, sections]
}

fn dashboard_controls(app: &App) -> Vec<Button> {
    let lang = app.language;
    vec![
        Button::new(
            lang.get("Reset", "重置"),
            Action::DashboardReset,
            false,
            !app.pending,
        ),
        Button::new(
            lang.get("Cancel", "取消"),
            Action::Navigate(Page::Overview),
            false,
            !app.pending,
        ),
        Button::new(
            lang.get("Save", "保存"),
            Action::DashboardSave,
            true,
            !app.pending,
        ),
    ]
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use super::*;

    #[test]
    fn diagnostics_keep_their_parent_and_preserve_the_requests_tab() {
        let directory = tempfile::tempdir().unwrap();
        let mut app = App::new(directory.path().to_owned(), Arc::new(|| {})).unwrap();
        app.navigate(Page::Activity);
        app.set_activity(Query::Dns(0));
        app.navigate(Page::Settings);
        Action::Rules.activate(&mut app);
        app.set_activity(Query::Rules(RULE_PAGE));
        assert_eq!(app.query(), Query::Rules(RULE_PAGE));

        let rules = Document::new(&app, &ChartData::default());
        assert!(rules.nav[4].selected);
        Action::activate(
            nextjson::from_str(&rules.back.unwrap().token).unwrap(),
            &mut app,
        );
        assert_eq!(app.page, Page::Settings);
        app.navigate(Page::Activity);
        assert_eq!(app.query(), Query::Dns(0));

        #[cfg(feature = "desktop")]
        app.shutdown();
    }
}
