mod accessibility;

use std::path::PathBuf;
use std::sync::Arc;

use rust_lib_arcadiaplus::clock::MonotonicInstant;
use tzcraft::Duration;
use winit::application::ApplicationHandler;
use winit::dpi::{LogicalSize, PhysicalSize};
use winit::event::{ElementState, MouseButton, MouseScrollDelta, WindowEvent};
use winit::event_loop::{ActiveEventLoop, ControlFlow, EventLoop, EventLoopProxy};
use winit::keyboard::{Key, ModifiersState, NamedKey};
use winit::raw_window_handle::{HasDisplayHandle, HasWindowHandle};
use winit::window::{CursorIcon, Theme, Window, WindowId};

use crate::engine::Source;
use crate::model::Page;
use crate::presentation::{Document, Tone};
use crate::renderer::Graphics;
use crate::renderer::batch::{Batch, MAX_GLYPH_PIXELS, MAX_SHAPES, Rect, rgba};
use crate::renderer::chart::Chart;
use crate::renderer::motion::Spring;
use crate::renderer::surface::Target;
use crate::renderer::text::Text;
use crate::screen::{self, Interaction, Layout};
use crate::session::Session;
use accessibility::{Accessibility, ROOT};

pub fn run() -> Result<(), String> {
    let directory = directories::ProjectDirs::from("com", "blueokanna", "ArcadiaPro")
        .ok_or("The application data directory is unavailable")?
        .data_dir()
        .to_path_buf();
    migrate_native_storage(&directory)
        .map_err(|error| format!("Migrate the local Arcadia profile: {error}"))?;
    let event_loop = EventLoop::<Event>::with_user_event()
        .build()
        .map_err(|error| error.to_string())?;
    let mut app = Application {
        directory,
        wake: event_loop.create_proxy(),
        host: None,
        error: None,
    };
    event_loop
        .run_app(&mut app)
        .map_err(|error| error.to_string())?;
    match app.error {
        Some(error) => {
            rfd::MessageDialog::new()
                .set_title("ArcadiaPro")
                .set_description(&error)
                .set_level(rfd::MessageLevel::Error)
                .show();
            Err(error)
        }
        None => Ok(()),
    }
}

fn migrate_native_storage(destination: &std::path::Path) -> std::io::Result<()> {
    if destination.exists() {
        return Ok(());
    }
    let Some(previous) = directories::ProjectDirs::from("com", "ArcadiaPlus", "ArcadiaPlus Native")
    else {
        return Ok(());
    };
    let previous = previous.data_local_dir();
    let files = ["active-profile", "appearance"];
    if !files.iter().any(|name| previous.join(name).is_file()) {
        return Ok(());
    }
    let parent = destination
        .parent()
        .ok_or_else(|| std::io::Error::other("The application directory has no parent"))?;
    std::fs::create_dir_all(parent)?;
    let staging = tempfile::Builder::new()
        .prefix(".arcadia-migration-")
        .tempdir_in(parent)?;
    for name in files {
        let source = previous.join(name);
        if source.is_file() {
            let copy = staging.path().join(name);
            std::fs::copy(source, &copy)?;
            std::fs::File::options()
                .write(true)
                .open(copy)?
                .sync_all()?;
        }
    }
    match std::fs::rename(staging.path(), destination) {
        Ok(()) => Ok(()),
        Err(_) if destination.is_dir() => Ok(()),
        Err(error) => Err(error),
    }
}

struct Application {
    directory: PathBuf,
    wake: EventLoopProxy<Event>,
    host: Option<Host>,
    error: Option<String>,
}

enum Event {
    Engine,
    Accessibility(accesskit_winit::Event),
}

impl From<accesskit_winit::Event> for Event {
    fn from(event: accesskit_winit::Event) -> Self {
        Self::Accessibility(event)
    }
}

impl ApplicationHandler<Event> for Application {
    fn exiting(&mut self, _: &ActiveEventLoop) {
        if let Some(host) = self.host.take() {
            host.shutdown();
        }
    }
    fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        if self.host.is_some() {
            return;
        }
        match Host::open(event_loop, self.directory.clone(), self.wake.clone()) {
            Ok(mut host) => {
                host.read();
                self.host = Some(host);
            }
            Err(error) => {
                self.error = Some(error);
                event_loop.exit();
            }
        }
    }

    fn user_event(&mut self, _: &ActiveEventLoop, event: Event) {
        let Some(host) = &mut self.host else {
            return;
        };
        match event {
            Event::Engine => host.read(),
            Event::Accessibility(event) if event.window_id == host.window.id() => {
                match event.window_event {
                    accesskit_winit::WindowEvent::InitialTreeRequested => {
                        host.accessibility.dirty = true;
                        host.window.request_redraw();
                    }
                    accesskit_winit::WindowEvent::ActionRequested(request) => {
                        host.accessible_action(request)
                    }
                    accesskit_winit::WindowEvent::AccessibilityDeactivated => {}
                }
            }
            Event::Accessibility(_) => {}
        }
    }

    fn window_event(&mut self, event_loop: &ActiveEventLoop, id: WindowId, event: WindowEvent) {
        let Some(host) = self.host.as_mut().filter(|host| host.window.id() == id) else {
            return;
        };
        if matches!(event, WindowEvent::CloseRequested | WindowEvent::Destroyed) {
            if let Some(host) = self.host.take() {
                host.shutdown();
            }
            event_loop.exit();
            return;
        }
        if let Err(error) = host.event(event) {
            self.error = Some(error);
            if let Some(host) = self.host.take() {
                host.shutdown();
            }
            event_loop.exit();
        }
    }

    fn about_to_wait(&mut self, event_loop: &ActiveEventLoop) {
        let Some(host) = &mut self.host else {
            return;
        };
        let now = MonotonicInstant::now();
        if host.read_due.is_some_and(|deadline| deadline <= now) {
            host.read();
        }
        if host.frame_due.is_some_and(|deadline| deadline <= now) {
            host.frame_due = None;
            host.window.request_redraw();
        }
        match host.read_due.into_iter().chain(host.frame_due).min() {
            Some(deadline) => {
                let delay = deadline.saturating_duration_since(MonotonicInstant::now());
                let timeout = delay
                    .to_std()
                    .expect("deadline fits the event loop timeout");
                event_loop.set_control_flow(ControlFlow::wait_duration(timeout));
            }
            None => event_loop.set_control_flow(ControlFlow::Wait),
        }
    }
}

struct Host {
    graphics: Graphics,
    accessibility: Accessibility,
    window: Window,
    session: Session,
    locale: String,
    document: Option<Document>,
    layout: Option<Layout>,
    chart: Chart,
    batch: Batch,
    text: Text,
    size: PhysicalSize<u32>,
    scale: f32,
    occluded: bool,
    refresh: bool,
    read_due: Option<MonotonicInstant>,
    frame_due: Option<MonotonicInstant>,
    last_frame: MonotonicInstant,
    scroll: f32,
    home_scroll: f32,
    entry: Spring,
    indicator: Spring,
    pointer: Option<[f32; 2]>,
    hover: Option<String>,
    pressed: Option<String>,
    focus: Option<String>,
    modifiers: ModifiersState,
}

impl Host {
    fn open(
        event_loop: &ActiveEventLoop,
        path: PathBuf,
        wake: EventLoopProxy<Event>,
    ) -> Result<Self, String> {
        let attributes = Window::default_attributes()
            .with_title("ArcadiaPro")
            .with_inner_size(LogicalSize::new(1024.0, 740.0))
            .with_min_inner_size(LogicalSize::new(440.0, 440.0))
            .with_visible(false);
        let window = event_loop
            .create_window(attributes)
            .map_err(|error| error.to_string())?;
        let accessibility = Accessibility::new(accesskit_winit::Adapter::with_event_loop_proxy(
            event_loop,
            &window,
            wake.clone(),
        ));
        let target = Target::Desktop(
            window
                .display_handle()
                .map_err(|error| error.to_string())?
                .as_raw(),
            window
                .window_handle()
                .map_err(|error| error.to_string())?
                .as_raw(),
        );
        // Graphics is destroyed before the window, including on early return.
        let graphics = unsafe { Graphics::open(target, [MAX_SHAPES, MAX_GLYPH_PIXELS]) }?;
        let session = Session::new(
            path,
            Arc::new(move || {
                let _ = wake.send_event(Event::Engine);
            }),
        )
        .map_err(|error| error.to_string())?;
        let scale = window.scale_factor() as f32;
        let size = window.inner_size();
        window.set_visible(true);
        Ok(Self {
            graphics,
            accessibility,
            window,
            session,
            locale: sys_locale::get_locale().unwrap_or_default(),
            document: None,
            layout: None,
            chart: Chart::new(),
            batch: Batch::default(),
            text: Text::new(),
            size,
            scale,
            occluded: false,
            refresh: true,
            read_due: None,
            frame_due: None,
            last_frame: MonotonicInstant::now(),
            scroll: 0.0,
            home_scroll: 0.0,
            entry: Spring::at(1.0),
            indicator: Spring::default(),
            pointer: None,
            hover: None,
            pressed: None,
            focus: None,
            modifiers: ModifiersState::default(),
        })
    }

    fn shutdown(self) {
        drop(self.graphics);
        drop(self.accessibility);
        drop(self.window);
        self.session.shutdown();
    }

    fn read(&mut self) {
        self.session.environment(
            self.window.theme() == Some(Theme::Dark),
            reduced_motion(),
            &self.locale,
        );
        let update = self.session.read();
        self.read_due = (update.delay_ms >= 0)
            .then(|| MonotonicInstant::after(Duration::from_millis(i128::from(update.delay_ms))));
        if let Some(document) = update.document {
            self.accessibility.dirty = true;
            if let Some(old) = self.document.as_ref()
                && old.page != document.page
            {
                if old.page == Page::Overview {
                    self.home_scroll = self.scroll;
                }
                (self.scroll, self.entry) = if document.page == Page::Overview {
                    (self.home_scroll, Spring::at(1.0))
                } else {
                    (0.0, Spring::default())
                };
                self.last_frame = MonotonicInstant::now();
                self.focus = None;
                self.hover = None;
                self.pressed = None;
            }
            let needs_layout = self
                .document
                .as_ref()
                .is_none_or(|previous| !previous.same_layout(&document));
            self.document = Some(document);
            if needs_layout {
                self.layout = None;
                self.invalidate();
            } else if !self.occluded {
                self.window.request_redraw();
            }
        }
    }

    fn event(&mut self, event: WindowEvent) -> Result<(), String> {
        self.accessibility.event(&self.window, &event);
        match event {
            WindowEvent::RedrawRequested => self.frame()?,
            WindowEvent::Resized(size) => {
                self.size = size;
                self.layout = None;
                self.invalidate();
            }
            WindowEvent::ScaleFactorChanged { scale_factor, .. } => {
                self.scale = scale_factor as f32;
                self.layout = None;
                self.invalidate();
            }
            WindowEvent::ThemeChanged(_) | WindowEvent::Focused(true) => self.read(),
            WindowEvent::Occluded(occluded) => {
                self.occluded = occluded;
                if occluded {
                    self.frame_due = None;
                } else {
                    self.invalidate();
                }
            }
            WindowEvent::CursorMoved { position, .. } => {
                self.pointer = Some([position.x as f32, position.y as f32]);
                self.update_hover();
            }
            WindowEvent::CursorLeft { .. } => {
                self.pointer = None;
                self.pressed = None;
                self.update_hover();
            }
            WindowEvent::Focused(false) => {
                self.pressed = None;
                self.invalidate();
            }
            WindowEvent::MouseInput {
                state,
                button: MouseButton::Left,
                ..
            } => {
                if state == ElementState::Pressed {
                    self.pressed.clone_from(&self.hover);
                    self.focus = None;
                } else if let Some(token) = self
                    .pressed
                    .take()
                    .filter(|token| Some(token) == self.hover.as_ref())
                {
                    self.activate(&token);
                }
                self.invalidate();
            }
            WindowEvent::MouseWheel { delta, .. } => {
                let pixels = match delta {
                    MouseScrollDelta::LineDelta(_, y) => y * 38.0 * self.scale,
                    MouseScrollDelta::PixelDelta(point) => point.y as f32,
                };
                self.scroll_by(-pixels);
            }
            WindowEvent::ModifiersChanged(modifiers) => self.modifiers = modifiers.state(),
            WindowEvent::KeyboardInput { event, .. } if event.state == ElementState::Pressed => {
                match event.logical_key {
                    Key::Named(NamedKey::Tab) => self.focus_next(self.modifiers.shift_key()),
                    Key::Named(NamedKey::Escape) if !event.repeat => {
                        if let Some(back) = self.document.as_ref().and_then(|doc| doc.back.as_ref()).map(|back| back.token.clone()) {
                            self.activate(&back);
                        }
                    }
                    Key::Named(NamedKey::Enter | NamedKey::Space) if !event.repeat => {
                        if let Some(token) = self.focus.clone() {
                            self.activate(&token);
                        }
                    }
                    Key::Named(NamedKey::PageUp) => self.scroll_by(-0.8 * self.size.height as f32),
                    Key::Named(NamedKey::PageDown) => self.scroll_by(0.8 * self.size.height as f32),
                    Key::Named(NamedKey::ArrowUp) => self.scroll_by(-38.0 * self.scale),
                    Key::Named(NamedKey::ArrowDown) => self.scroll_by(38.0 * self.scale),
                    _ => {}
                }
            }
            _ => {}
        }
        Ok(())
    }

    fn activate(&mut self, token: &str) {
        if self.session.action(token)
            && let Some(path) = rfd::FileDialog::new().set_parent(&self.window).pick_file()
        {
            self.session.import(Some(Source::Path(path)));
        }
        self.read();
    }

    fn invalidate(&mut self) {
        self.refresh = true;
        self.accessibility.dirty = true;
        if !self.occluded {
            self.window.request_redraw();
        }
    }

    fn accessible_action(&mut self, request: accesskit::ActionRequest) {
        use accesskit::Action;
        if request.target_tree != accesskit::TreeId::ROOT {
            return;
        }
        if request.target_node == ROOT {
            let page = 0.8 * self.size.height as f32;
            match request.action {
                Action::ScrollUp => self.scroll_by(-page),
                Action::ScrollDown => self.scroll_by(page),
                _ => {}
            }
            return;
        }
        if let Some((token, rect)) = self.accessibility.target(request.target_node) {
            match request.action {
                Action::Click => self.activate(&token),
                Action::Focus => self.focus_on(token, rect),
                _ => {}
            }
        }
    }

    fn scroll_by(&mut self, delta: f32) {
        if let Some(layout) = &self.layout {
            let position = (self.scroll + delta).clamp(0.0, layout.scroll_limit);
            if self.scroll == position {
                return;
            }
            self.scroll = position;
            self.graphics.invalidate(layout.content);
            self.accessibility.dirty = true;
            if !self.occluded {
                self.window.request_redraw();
            }
            self.update_hover();
        }
    }

    fn update_hover(&mut self) {
        let hovered = self.pointer.and_then(|point| {
            let (document, layout) = self.document.as_ref().zip(self.layout.as_ref())?;
            layout.visible_buttons(document, self.scroll)
                .find(|(button, rect)| button.enabled && rect.contains(point))
                .map(|(button, _)| button.token.clone())
        });
        if self.hover != hovered {
            self.hover = hovered;
            self.window.set_cursor(if self.hover.is_some() {
                CursorIcon::Pointer
            } else {
                CursorIcon::Default
            });
            self.invalidate();
        }
    }

    fn focus_next(&mut self, reverse: bool) {
        let Some((document, layout)) = self.document.as_ref().zip(self.layout.as_ref()) else {
            return;
        };
        let actions = document
            .nav
            .iter()
            .map(|button| (button, None))
            .chain(layout.heading_actions(document).map(|(button, _)| (button, None)))
            .chain(
                document
                    .cards
                    .iter()
                    .zip(&layout.cards)
                    .flat_map(|(card, geometry)| {
                        card.buttons
                            .iter()
                            .zip(&geometry.buttons)
                            .map(|(button, rect)| (button, Some(*rect)))
                    }),
            )
            .filter(|(button, _)| button.enabled)
            .collect::<Vec<_>>();
        if actions.is_empty() {
            return;
        }
        let current = actions
            .iter()
            .position(|(button, _)| Some(&button.token) == self.focus.as_ref());
        let next = if reverse {
            current
                .filter(|&index| index != 0)
                .map_or(actions.len() - 1, |index| index - 1)
        } else {
            current.map_or(0, |index| (index + 1) % actions.len())
        };
        let (button, rect) = actions[next];
        self.focus_on(button.token.clone(), rect);
    }

    fn focus_on(&mut self, token: String, rect: Option<Rect>) {
        self.focus = Some(token);
        if let Some((rect, layout)) = rect.zip(self.layout.as_ref()) {
            let visible = rect.offset(0.0, -self.scroll);
            let delta = if visible.y < layout.content.y {
                visible.y - layout.content.y
            } else {
                (visible.bottom() - layout.content.bottom()).max(0.0)
            };
            self.scroll_by(delta);
        }
        self.invalidate();
    }

    fn frame(&mut self) -> Result<(), String> {
        if self.occluded || self.size.width == 0 || self.size.height == 0 {
            return Ok(());
        }
        let deadline = MonotonicInstant::after(self.frame_interval());
        let Some([width, height]) = self
            .graphics
            .prepare([self.size.width, self.size.height])
            .map_err(|error| error.to_string())?
        else {
            self.frame_due = Some(deadline);
            return Ok(());
        };
        let Some(document) = &self.document else {
            return Ok(());
        };
        let screen = Rect::new(0.0, 0.0, width as f32, height as f32);
        let scale = self.scale;
        if self.layout.is_none() {
            let layout = Layout::build(document, &mut self.text, screen, scale)?;
            self.scroll = self.scroll.min(layout.scroll_limit);
            self.layout = Some(layout);
            self.refresh = true;
        }
        let layout = self.layout.as_ref().expect("layout built before drawing");
        self.accessibility
            .publish(document, layout, self.scroll, self.focus.as_deref());
        let now = MonotonicInstant::now();
        let elapsed = now
            .saturating_duration_since(self.last_frame)
            .as_seconds_f64() as f32;
        self.last_frame = now;
        let selected = document
            .nav
            .iter()
            .position(|button| button.selected)
            .unwrap_or(0);
        let old_entry = self.entry.value;
        let old_indicator = self.indicator.value;
        let entering = self.entry.step(1.0, elapsed, 20.0, document.reduced_motion);
        let navigating =
            self.indicator
                .step(selected as f32, elapsed, 22.0, document.reduced_motion);
        if self.refresh {
            self.graphics.invalidate(screen);
            self.refresh = false;
        } else {
            if old_entry != self.entry.value {
                self.graphics.invalidate(layout.content);
            }
            if old_indicator != self.indicator.value
                && let Some(nav) = layout.navigation.first().zip(layout.navigation.last())
            {
                self.graphics
                    .invalidate(nav.0.union(*nav.1).padded(2.0 * scale));
            }
        }
        let entry_offset = (1.0 - self.entry.value).clamp(0.0, 1.0) * 12.0 * scale;
        let card_offset = entry_offset - self.scroll;
        let mut moving = entering || navigating;
        if let Some(position) = document
            .cards
            .iter()
            .position(|card| card.tone == Tone::Chart)
        {
            let bounds = layout.cards[position].bounds.offset(0.0, card_offset);
            if bounds.intersection(layout.content).is_some() {
                let feed = self.session.chart.clone();
                let (damage, animating) = self.chart.update(bounds, scale, feed, now);
                if let Some(damage) = damage.and_then(|area| area.intersection(layout.content)) {
                    self.graphics.invalidate(damage);
                }
                moving |= animating;
            }
        }
        if self.graphics.pending() {
            self.batch.clear();
            screen::paint(
                &mut self.batch,
                &mut self.text,
                &self.chart,
                document,
                layout,
                &Interaction {
                    scroll: -card_offset,
                    selection: self.indicator.value,
                    hover: self.hover.as_deref(),
                    pressed: self.pressed.as_deref(),
                    focus: self.focus.as_deref(),
                },
            );
            self.window.pre_present_notify();
            moving |= self
                .graphics
                .paint(&self.batch, rgba(document.palette.surface, 1.0))
                .map_err(|error| format!("Vulkan presentation failed: {error}"))?;
        }
        if moving {
            self.frame_due = Some(deadline);
        }
        Ok(())
    }

    fn frame_interval(&self) -> Duration {
        let rate_millihertz = self
            .window
            .current_monitor()
            .and_then(|monitor| monitor.refresh_rate_millihertz())
            .unwrap_or(60_000)
            .max(24_000);
        let rate_millihertz = i128::from(rate_millihertz);
        Duration::from_nanos((1_000_000_000_000 + rate_millihertz / 2) / rate_millihertz)
    }
}

#[cfg(windows)]
fn reduced_motion() -> bool {
    #[link(name = "user32")]
    unsafe extern "system" {
        fn SystemParametersInfoW(action: u32, parameter: u32, value: *mut i32, flags: u32) -> i32;
    }
    const SPI_GETCLIENTAREAANIMATION: u32 = 0x1042;
    let mut enabled = 1;
    (unsafe { SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &mut enabled, 0) }) != 0
        && enabled == 0
}

#[cfg(not(windows))]
fn reduced_motion() -> bool {
    false
}
