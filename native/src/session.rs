use std::path::PathBuf;
use std::sync::Arc;

use rust_lib_arcadiaplus::clock::MonotonicInstant;
use tzcraft::Duration;

use crate::engine::{Command, Source};
use crate::model::{App, Language, Page};
use crate::presentation::{Action, Document, HostAction};
#[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
use crate::screen::viewport::Viewport;

pub const HISTORY: usize = 60;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ChartData {
    pub samples: [[u64; 2]; HISTORY],
    pub speed: [u64; 2],
    pub totals: [u64; 2],
    pub route_totals: [u64; 2],
    pub dark: bool,
    pub language: Language,
    pub reduced: bool,
}

impl Default for ChartData {
    fn default() -> Self {
        Self {
            samples: [[0; 2]; HISTORY],
            speed: [0; 2],
            totals: [0; 2],
            route_totals: [0; 2],
            dark: false,
            language: Language::default(),
            reduced: false,
        }
    }
}

impl ChartData {
    fn new(app: &App, dark: bool, reduced: bool) -> Self {
        let mut data = Self {
            dark,
            language: app.language,
            reduced,
            ..Self::default()
        };
        for (slot, sample) in data.samples.iter_mut().rev().zip(app.rates.iter().rev()) {
            *slot = *sample;
        }
        if let Some(traffic) = &app.traffic {
            let stats = &traffic.stats;
            data.speed = [stats.download_speed, stats.upload_speed];
            data.totals = [stats.download, stats.upload];
            data.route_totals = [
                stats.direct_download.saturating_add(stats.direct_upload),
                stats.proxy_download.saturating_add(stats.proxy_upload),
            ];
        }
        data
    }
}

#[cfg(feature = "desktop")]
pub struct Update {
    pub document: Option<Document>,
    pub delay_ms: i32,
}

pub struct Snapshot {
    pub document: Document,
    pub chart: ChartData,
}

pub struct Session {
    #[cfg(feature = "desktop")]
    pub chart: ChartData,
    #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
    pub viewport: Arc<Viewport>,
    app: App,
    dirty: bool,
    system_dark: bool,
    reduced_motion: bool,
    warm_memory_sample: Option<MonotonicInstant>,
}

impl Session {
    #[cfg(feature = "desktop")]
    pub fn set_renderer_description(&mut self, description: String) {
        self.app.renderer_description = description;
        self.dirty = true;
    }

    #[cfg(feature = "desktop")]
    pub fn shutdown(self) {
        self.app.shutdown();
    }

    pub fn new(directory: PathBuf, wake: Arc<dyn Fn() + Send + Sync>) -> std::io::Result<Self> {
        Ok(Self {
            #[cfg(feature = "desktop")]
            chart: ChartData::default(),
            #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
            viewport: Arc::default(),
            app: App::new(directory, wake)?,
            dirty: true,
            system_dark: false,
            reduced_motion: false,
            warm_memory_sample: Some(MonotonicInstant::after(Duration::from_millis(900))),
        })
    }

    pub fn action(&mut self, token: &str) -> HostAction {
        let Ok(action) = nextjson::from_str::<Action>(token) else {
            return HostAction::None;
        };
        self.dirty = true;
        action.activate(&mut self.app)
    }

    pub fn take_clipboard(&mut self) -> Option<String> {
        self.app
            .clipboard_address
            .take()
            .map(|address| address.to_string())
    }

    #[cfg(target_os = "android")]
    pub fn android_vpn(&mut self, state: crate::model::AndroidVpn) {
        use crate::model::AndroidVpn;

        if self.app.vpn != state {
            self.app.vpn = state;
            self.dirty = true;
            if state == AndroidVpn::Failed {
                self.app.error(self.app.language.get(
                    "Android could not start or stop the VPN",
                    "Android 无法启动或停止 VPN",
                ));
            }
        }
    }

    #[cfg(target_os = "android")]
    pub fn vpn_mtu(&self) -> Option<u16> {
        self.app.vpn_mtu()
    }

    #[cfg(feature = "desktop")]
    pub fn clipboard_failed(&mut self) {
        self.app.error(
            self.app
                .language
                .get("The clipboard is unavailable", "无法访问剪贴板"),
        );
        self.dirty = true;
    }

    pub fn environment(&mut self, system_dark: bool, reduced_motion: bool, locale: &str) {
        let language = Language::from_tag(locale);
        self.dirty |= (self.system_dark, self.reduced_motion, self.app.language)
            != (system_dark, reduced_motion, language);
        self.system_dark = system_dark;
        self.reduced_motion = reduced_motion;
        self.app.language = language;
    }

    pub fn dark(&self) -> bool {
        self.app.appearance.is_dark(self.system_dark)
    }

    pub fn import(&mut self, source: Option<Source>) {
        match source {
            Some(source) => self.app.import(source),
            None => self.app.error(self.app.language.get(
                "The selected document could not be opened",
                "无法打开所选配置",
            )),
        }
        self.dirty = true;
    }

    pub fn import_subscription(&mut self, url: Option<String>) {
        if self.app.page != Page::Profiles || self.app.pending || self.app.running {
            return;
        }
        if let Some(url) = url.filter(|url| !url.trim().is_empty()) {
            self.app.command(Command::ImportSubscription(url));
        } else {
            let language = self.app.language;
            self.app.error(if cfg!(feature = "desktop") {
                language.get("Copy a subscription URL first", "请先复制订阅网址")
            } else {
                language.get("Enter a subscription URL", "请输入订阅网址")
            });
        }
        self.dirty = true;
    }

    pub fn import_clipboard(&mut self, text: Option<String>) {
        if self.app.page != Page::Profiles || self.app.pending || self.app.running {
            return;
        }
        let Some(text) = text.filter(|text| !text.trim().is_empty()) else {
            self.app.error(self.app.language.get(
                "Copy a profile or subscription URL first",
                "请先复制配置或订阅网址",
            ));
            self.dirty = true;
            return;
        };
        if text.trim().split_once("://").is_some_and(|(scheme, rest)| {
            (scheme.eq_ignore_ascii_case("https") || scheme.eq_ignore_ascii_case("http"))
                && !rest.chars().any(char::is_whitespace)
        }) {
            self.import_subscription(Some(text));
        } else {
            self.import(Some(Source::Text(text, "Clipboard")));
        }
    }

    #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
    pub fn scan_qr(&mut self, text: Option<String>) {
        if self.app.page != Page::Profiles || self.app.pending || self.app.running {
            return;
        }
        match text.map(crate::engine::QrCandidate::new) {
            Some(Ok(candidate)) => self.app.review_qr(candidate),
            Some(Err(error)) => self.app.error(&error),
            None => self.app.error(
                self.app
                    .language
                    .get("The QR scanner is unavailable", "无法使用二维码扫描器"),
            ),
        }
        self.dirty = true;
    }

    #[cfg(feature = "desktop")]
    pub fn read(&mut self) -> Update {
        let (snapshot, delay_ms) = self.refresh();
        let document = snapshot.map(|snapshot| {
            self.chart = snapshot.chart;
            snapshot.document
        });
        Update { document, delay_ms }
    }

    #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
    pub fn poll(&mut self) -> i32 {
        let (snapshot, delay_ms) = self.refresh();
        if let Some(snapshot) = snapshot {
            self.viewport.update(snapshot);
        }
        delay_ms
    }

    #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
    pub fn back(&mut self) -> bool {
        let Some(page) = self
            .app
            .parent
            .or_else(|| (self.app.page != Page::Overview).then_some(Page::Overview))
        else {
            return false;
        };
        self.app.navigate(page);
        self.dirty = true;
        true
    }

    #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
    pub fn input(&mut self, kind: i32, x: f32, y: f32) -> HostAction {
        self.viewport
            .input(self.app.page, kind, [x, y])
            .map_or(HostAction::None, |token| self.action(&token))
    }

    #[cfg(any(target_os = "android", target_os = "ios", target_env = "ohos"))]
    pub fn accessible_action(&mut self, token: &str) -> HostAction {
        if self.viewport.has_action(self.app.page, token) {
            self.action(token)
        } else {
            HostAction::None
        }
    }

    fn refresh(&mut self) -> (Option<Snapshot>, i32) {
        let (changed, delay) = self.app.refresh();
        // The first model snapshot can predate Vulkan and font initialization.
        // Resample once after startup, then let normal model updates refresh the gauges.
        let mut delay = delay;
        if self.app.page == Page::Overview
            && let Some(due) = self.warm_memory_sample
        {
            let remaining = due.saturating_duration_since(MonotonicInstant::now());
            if remaining.is_zero() {
                self.warm_memory_sample = None;
                self.dirty = true;
            } else {
                delay = Some(delay.map_or(remaining, |delay| delay.min(remaining)));
            }
        }
        let snapshot = if std::mem::take(&mut self.dirty) || changed {
            let dark = self.dark();
            let chart = ChartData::new(&self.app, dark, self.reduced_motion);
            let document = Document::new(&self.app, &chart);
            Some(Snapshot { document, chart })
        } else {
            None
        };
        let delay_ms = delay.map_or(-1, |value| {
            value.as_millis().clamp(1, i128::from(i32::MAX)) as i32
        });
        (snapshot, delay_ms)
    }
}
