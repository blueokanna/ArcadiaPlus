use std::mem::discriminant;

use rust_lib_arcadiaplus::native::DIAGNOSTIC_PAGE_SIZE;
use serde::{Deserialize, Serialize};

use crate::appearance::{Colors, Preference};
use crate::engine::{Command, Detail, Query, RULE_PAGE};
use crate::model::{App, Language, Page, byte_count};
use crate::renderer::chart::{ChartLayout, LAYOUT as TRAFFIC_LAYOUT};
use crate::session::ChartData;

#[derive(Debug, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Action {
    Navigate(Page),
    Activity(Query),
    Rules,
    Refresh,
    Import,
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
    Dismiss,
}

impl Action {
    pub fn activate(self, app: &mut App) -> bool {
        match self {
            Self::Navigate(page) => app.navigate(page),
            Self::Activity(
                query @ (Query::Connections(_) | Query::Rules(_) | Query::Logs(_) | Query::Dns(_)),
            ) => {
                app.set_activity(query);
            }
            Self::Rules => app.navigate(Page::Rules),
            Self::Refresh => app.refresh_now(),
            Self::Import if !app.pending && !app.running => {
                app.navigate(Page::Profiles);
                return true;
            }
            Self::Start if app.profile.is_some() && !app.running => app.command(Command::Start),
            Self::Stop if app.running => app.command(Command::Stop),
            Self::Mode(mode @ 1..=3) if app.running => app.command(Command::Mode(mode)),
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
            #[cfg(windows)]
            Self::SystemProxy(enabled) if !enabled || app.running => {
                app.command(Command::SystemProxy(enabled))
            }
            Self::Appearance(preference) => app.command(Command::Appearance(preference)),
            Self::Dismiss => app.error = None,
            _ => {}
        }
        false
    }
}

#[derive(Debug, PartialEq, Eq, Serialize)]
pub struct Button {
    pub label: String,
    pub token: String,
    pub selected: bool,
    pub enabled: bool,
}

impl Button {
    fn new(label: impl Into<String>, action: Action, selected: bool, enabled: bool) -> Self {
        Self {
            label: label.into(),
            token: serde_json::to_string(&action).expect("typed action is serializable"),
            selected,
            enabled,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Tone {
    #[default]
    Normal,
    Primary,
    Error,
    Chart,
}

#[derive(Debug, PartialEq, Eq, Serialize)]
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
}

#[derive(Debug, Serialize)]
pub struct Document {
    pub page: Page,
    pub title: &'static str,
    pub nav: Vec<Button>,
    pub back: Option<Button>,
    pub refresh: Option<Button>,
    pub cards: Vec<Card>,
    pub traffic_layout: ChartLayout,
    pub palette: Colors,
    pub dark: bool,
    pub reduced_motion: bool,
}

impl Document {
    pub fn same_layout(&self, other: &Self) -> bool {
        self.page == other.page
            && self.title == other.title
            && self.palette == other.palette
            && self.nav == other.nav
            && self.back == other.back
            && self.refresh == other.refresh
            && self.cards.len() == other.cards.len()
            && self.cards.iter().zip(&other.cards).all(|(before, after)| {
                before == after
                    || (before.tone == Tone::Chart
                        && after.tone == Tone::Chart
                        && before.id == after.id)
            })
    }

    pub fn new(app: &App, chart: &ChartData) -> Self {
        let mut cards = match app.page {
            Page::Overview => overview(app, chart),
            Page::Profiles => profiles(app),
            Page::Proxies => proxies(app),
            Page::Activity | Page::Rules | Page::Logs => activity(app),
            Page::Settings => settings(app),
        };
        if let Some(error) = &app.error {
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
            page: app.page,
            title: app.page.label(app.language),
            nav: Page::ALL
                .iter()
                .map(|&page| {
                    Button::new(
                        page.label(app.language),
                        Action::Navigate(page),
                        page == app.parent.unwrap_or(app.page),
                        true,
                    )
                })
                .collect(),
            back: app.parent.map(|page| {
                Button::new(
                    app.language.get("Back", "返回"),
                    Action::Navigate(page),
                    false,
                    true,
                )
            }),
            refresh: matches!(
                app.page,
                Page::Overview | Page::Proxies | Page::Activity | Page::Rules | Page::Logs
            )
            .then(|| {
                Button::new(
                    app.language.get("Refresh", "刷新"),
                    Action::Refresh,
                    false,
                    !app.pending,
                )
            }),
            cards,
            traffic_layout: TRAFFIC_LAYOUT,
            palette: Colors::new(chart.dark),
            dark: chart.dark,
            reduced_motion: chart.reduced,
        }
    }
}

fn overview(app: &App, data: &ChartData) -> Vec<Card> {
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
        (false, false) => (
            lang.get("Add Profile", "添加配置"),
            Action::Navigate(Page::Profiles),
        ),
    };
    let mut engine = Card::new("engine", lang.get("Corduit engine", "Corduit 内核"))
        .tone(Tone::Primary)
        .line(status)
        .line(caption);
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
    for (mode, label) in [
        (3, lang.get("Rule", "规则")),
        (1, lang.get("Global", "全局")),
        (2, lang.get("Direct", "直连")),
    ] {
        quick.buttons.push(Button::new(
            label,
            Action::Mode(mode),
            app.mode == Some(mode),
            app.running && !app.pending,
        ));
    }
    quick.buttons.push(Button::new(
        lang.get("Rule diagnostics", "规则诊断"),
        Action::Rules,
        false,
        true,
    ));
    let mut cards = vec![engine, quick, chart];
    if let Some(traffic) = &app.traffic {
        cards.push(
            Card::new("session", lang.get("Session", "会话")).line(format!(
                "{} {} · ↓ {}  ↑ {}",
                traffic.connection_count,
                lang.get("connections", "条连接"),
                byte_count(traffic.stats.download),
                byte_count(traffic.stats.upload),
            )),
        );
    }
    cards
}

fn profiles(app: &App) -> Vec<Card> {
    let lang = app.language;
    let mut cards = Vec::new();
    if let Some(profile) = &app.profile {
        cards.push(
            Card::new("profile", &profile.name)
                .tone(Tone::Primary)
                .line(byte_count(profile.bytes as u64)),
        );
        let mut listeners = Card::new("listeners", lang.get("Local listeners", "本地监听"));
        listeners.lines.extend(
            profile
                .listeners
                .iter()
                .map(|listener| format!("{}  {}", listener.protocol, listener.address)),
        );
        cards.push(listeners);
    } else {
        cards.push(
            Card::new("empty", lang.get("No profile imported", "尚未导入配置")).line(lang.get(
                "Choose a portable Corduit, Mihomo or sing-box document.",
                "选择可移植的 Corduit、Mihomo 或 sing-box 配置。",
            )),
        );
    }
    let mut file = Card::new("file", "");
    file.buttons.push(Button::new(
        if app.profile.is_some() {
            lang.get("Replace profile", "更换配置")
        } else {
            lang.get("Import file", "导入文件")
        },
        Action::Import,
        true,
        !app.pending && !app.running,
    ));
    if app.running {
        file.lines.push(
            lang.get(
                "Stop the proxy to replace its active profile.",
                "停止代理后可以更换当前配置。",
            )
            .into(),
        );
    }
    cards.push(file);
    cards
}

fn proxies(app: &App) -> Vec<Card> {
    let lang = app.language;
    if !app.running {
        return vec![
            Card::new("stopped", lang.get("Proxy is stopped", "代理已停止")).line(lang.get(
                "Start the local proxy to manage its policy groups.",
                "启动本地代理后即可管理策略组。",
            )),
        ];
    }
    match app.detail_for(Query::Groups) {
        Some(Ok(Detail::Groups(groups))) if groups.is_empty() => vec![Card::new(
            "empty",
            lang.get("No policy groups", "没有策略组"),
        )],
        Some(Ok(Detail::Groups(groups))) => groups
            .iter()
            .map(|group| {
                let mut card =
                    Card::new(format!("group/{}", group.tag), &group.tag).line(&group.group_type);
                card.buttons.extend(group.proxies.iter().map(|member| {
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
                if group.proxies.contains(&group.selected) {
                    card.buttons.push(Button::new(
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
                    card.lines.push(latency.map_or_else(
                        || lang.get("Latency test failed", "延迟测试失败").into(),
                        |ms| format!("{member} · {ms} ms"),
                    ));
                }
                card
            })
            .collect(),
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
            Card::new("stopped", lang.get("Service Not Running", "服务未运行")).line(lang.get(
                "Start the service to view active connections",
                "启动服务后即可查看活动连接",
            )),
        );
        return cards;
    }
    match app.detail_for(query) {
        Some(Ok(Detail::Connections(window))) if window.total == 0 => {
            cards.push(
                Card::new("empty", lang.get("No active connections", "暂无活动连接")).line(
                    lang.get(
                        "Connections appear when traffic starts.",
                        "产生网络流量后将在这里显示连接。",
                    ),
                ),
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
    let mut appearance = Card::new("appearance", lang.get("Appearance", "外观"));
    appearance
        .buttons
        .extend(Preference::ALL.iter().map(|&preference| {
            Button::new(
                preference.label(lang),
                Action::Appearance(preference),
                app.appearance == preference,
                !app.pending,
            )
        }));
    let backend = if cfg!(any(target_os = "ios", target_os = "macos")) {
        "Vulkan · MoltenVK"
    } else {
        "Vulkan"
    };
    let graphics = Card::new("graphics", lang.get("Graphics", "图形")).line(backend);
    let mut tools = Card::new("diagnostics", lang.get("Diagnostics", "诊断"));
    tools.buttons.extend([
        Button::new(Page::Rules.label(lang), Action::Rules, false, true),
        Button::new(
            lang.get("View Logs", "查看日志"),
            Action::Navigate(Page::Logs),
            false,
            true,
        ),
    ]);
    #[cfg(windows)]
    {
        let active = app.system_proxy;
        let mut system = Card::new(
            "system-proxy",
            lang.get("Windows system proxy", "Windows 系统代理"),
        );
        system.buttons.push(Button::new(
            if active {
                lang.get("Restore system proxy settings", "恢复系统代理设置")
            } else {
                lang.get(
                    "Use ArcadiaPro as system proxy",
                    "使用 ArcadiaPro 作为系统代理",
                )
            },
            Action::SystemProxy(!active),
            active,
            !app.pending
                && (active
                    || (app.running
                        && app
                            .profile
                            .as_ref()
                            .and_then(crate::engine::system_proxy_port)
                            .is_some())),
        ));
        vec![appearance, system, tools, graphics]
    }
    #[cfg(not(windows))]
    vec![appearance, tools, graphics]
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
            serde_json::from_str(&rules.back.unwrap().token).unwrap(),
            &mut app,
        );
        assert_eq!(app.page, Page::Settings);
        app.navigate(Page::Activity);
        assert_eq!(app.query(), Query::Dns(0));

        #[cfg(feature = "desktop")]
        app.shutdown();
    }
}
