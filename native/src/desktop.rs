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
use winit::window::{CursorIcon, Theme, Window, WindowId};

use crate::appearance::RendererPreference;
use crate::engine::Source;
use crate::model::Page;
use crate::presentation::{Document, HostAction, Tone};
use crate::renderer::batch::{Atlas, Rect, rgba};
use crate::renderer::chart::Chart;
use crate::renderer::desktop::Graphics;
use crate::renderer::text::Text;
use crate::screen::navigation::{DestinationMotion, Indicator, NavigationDrag};
use crate::screen::{self, Interaction, Layout, ViewPosition};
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
    atlas: Atlas,
    text: Text,
    clipboard: Option<arboard::Clipboard>,
    size: PhysicalSize<u32>,
    scale: f32,
    occluded: bool,
    refresh: bool,
    read_due: Option<MonotonicInstant>,
    frame_due: Option<MonotonicInstant>,
    last_frame: MonotonicInstant,
    scroll: f32,
    scroll_target: f32,
    presented: Option<(Page, ViewPosition)>,
    destination: DestinationMotion,
    indicator: Indicator,
    navigation_drag: Option<NavigationDrag>,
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
        let preference = RendererPreference::startup_override().unwrap_or_else(|| {
            crate::engine::load_layout(&path)
                .unwrap_or_default()
                .renderer
        });
        // Graphics is destroyed before the window, including on early return.
        let graphics = unsafe { Graphics::open(&window, preference) }?;
        let mut session = Session::new(
            path,
            Arc::new(move || {
                let _ = wake.send_event(Event::Engine);
            }),
        )
        .map_err(|error| error.to_string())?;
        session.set_renderer_description(graphics.description());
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
            atlas: Atlas::default(),
            text: Text::new(),
            clipboard: None,
            size,
            scale,
            occluded: false,
            refresh: true,
            read_due: None,
            frame_due: None,
            last_frame: MonotonicInstant::now(),
            scroll: 0.0,
            scroll_target: 0.0,
            presented: None,
            destination: DestinationMotion::default(),
            indicator: Indicator::default(),
            navigation_drag: None,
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
                let scroll = self
                    .presented
                    .filter(|(page, _)| *page == old.page)
                    .map_or_else(
                        || self.destination.saved_scroll(old.page),
                        |(_, view)| view.scroll,
                    );
                self.scroll = self.destination.switch(old.page, document.page, scroll);
                self.scroll_target = self.scroll;
                self.last_frame = MonotonicInstant::now();
                self.focus = None;
                self.hover = None;
                self.pressed = None;
                self.navigation_drag = None;
            }
            let needs_layout = self
                .document
                .as_ref()
                .is_none_or(|previous| !previous.same_layout(&document));
            if !needs_layout
                && let Some(damage) = self.layout.as_ref().zip(self.document.as_ref()).and_then(
                    |(layout, previous)| {
                        layout.changed_cards(
                            previous,
                            &document,
                            self.view(),
                            document
                                .backdrop
                                .as_ref()
                                .map_or(0.0, |page| self.destination.saved_scroll(page.page)),
                        )
                    },
                )
            {
                self.graphics.invalidate(damage);
            }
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
                self.navigation_drag = None;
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
                let point = [position.x as f32, position.y as f32];
                self.pointer = Some(point);
                if let Some(drag) = &mut self.navigation_drag {
                    drag.update(point, self.scale);
                    if !drag.is_tap() {
                        self.pressed = None;
                        self.invalidate_navigation();
                    }
                } else {
                    self.update_hover();
                }
            }
            WindowEvent::CursorLeft { .. } => {
                self.pointer = None;
                self.pressed = None;
                self.cancel_navigation_drag();
                self.update_hover();
            }
            WindowEvent::Focused(false) => {
                self.pressed = None;
                self.cancel_navigation_drag();
                self.invalidate();
            }
            WindowEvent::MouseInput {
                state,
                button: MouseButton::Left,
                ..
            } => {
                if state == ElementState::Pressed {
                    self.update_hover();
                    self.pressed.clone_from(&self.hover);
                    self.focus = None;
                    self.navigation_drag =
                        self.layout
                            .as_ref()
                            .zip(self.pointer)
                            .and_then(|(layout, point)| {
                                NavigationDrag::begin(layout, point, self.indicator.position())
                            });
                } else {
                    let drag = self.navigation_drag.take();
                    self.update_hover();
                    let pressed = self.pressed.take();
                    let token = if let Some(drag) = drag.filter(|drag| !drag.is_tap()) {
                        drag.preview().and_then(|position| {
                            self.document
                                .as_ref()?
                                .nav
                                .get(position.round() as usize)
                                .filter(|button| button.enabled && !button.selected)
                                .map(|button| button.token.clone())
                        })
                    } else {
                        pressed.filter(|token| Some(token) == self.hover.as_ref())
                    };
                    if let Some(token) = token {
                        self.activate(&token);
                    }
                }
                self.invalidate();
            }
            WindowEvent::MouseWheel { delta, .. } => match delta {
                MouseScrollDelta::LineDelta(_, y) if y.is_finite() => {
                    self.scroll_wheel(-y * 38.0 * self.scale)
                }
                MouseScrollDelta::PixelDelta(point) if point.y.is_finite() => {
                    self.scroll_by(-point.y as f32)
                }
                _ => {}
            },
            WindowEvent::ModifiersChanged(modifiers) => self.modifiers = modifiers.state(),
            WindowEvent::KeyboardInput { event, .. } if event.state == ElementState::Pressed => {
                if self.navigate_with_key(&event.logical_key) {
                    return Ok(());
                }
                match event.logical_key {
                    Key::Named(NamedKey::Tab) => self.focus_next(self.modifiers.shift_key()),
                    Key::Named(NamedKey::Escape) if !event.repeat => {
                        if let Some(back) = self
                            .document
                            .as_ref()
                            .and_then(|doc| doc.back.as_ref())
                            .map(|back| back.token.clone())
                        {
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
        match self.session.action(token) {
            action @ (HostAction::PickProfile | HostAction::PickQrImage) => {
                let dialog = rfd::FileDialog::new().set_parent(&self.window);
                let dialog = if action == HostAction::PickQrImage {
                    dialog.add_filter("QR images", &["png", "jpg", "jpeg"])
                } else {
                    dialog
                };
                if let Some(path) = dialog.pick_file() {
                    self.session.import(Some(Source::Path(path)));
                }
            }
            action @ (HostAction::SubscriptionUrl | HostAction::Clipboard) => {
                let value = arboard::Clipboard::new()
                    .and_then(|mut clipboard| clipboard.get_text())
                    .ok();
                if action == HostAction::Clipboard {
                    self.session.import_clipboard(value);
                } else {
                    self.session.import_subscription(value);
                }
            }
            HostAction::CopyText => {
                if let Some(text) = self.session.take_clipboard() {
                    let result = if let Some(clipboard) = &mut self.clipboard {
                        clipboard.set_text(text)
                    } else {
                        arboard::Clipboard::new().and_then(|mut clipboard| {
                            clipboard.set_text(text)?;
                            self.clipboard = Some(clipboard);
                            Ok(())
                        })
                    };
                    if result.is_err() {
                        self.session.clipboard_failed();
                    }
                }
            }
            HostAction::None => {}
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

    fn invalidate_navigation(&mut self) {
        if let Some(area) = self.layout.as_ref().and_then(Layout::navigation_damage) {
            self.graphics.invalidate(area);
            if !self.occluded {
                self.window.request_redraw();
            }
        }
    }

    fn cancel_navigation_drag(&mut self) {
        if self.navigation_drag.take().is_some() {
            self.invalidate_navigation();
        }
    }

    fn navigate_with_key(&mut self, key: &Key) -> bool {
        let Some((document, layout)) = self.document.as_ref().zip(self.layout.as_ref()) else {
            return false;
        };
        let Some(focused) = document
            .nav
            .iter()
            .position(|button| Some(&button.token) == self.focus.as_ref())
        else {
            return false;
        };
        let count = document.nav.len();
        let vertical = layout.rail.is_some();
        let index = match key {
            Key::Named(NamedKey::ArrowUp) if vertical => (focused + count - 1) % count,
            Key::Named(NamedKey::ArrowDown) if vertical => (focused + 1) % count,
            Key::Named(NamedKey::ArrowLeft) if !vertical => (focused + count - 1) % count,
            Key::Named(NamedKey::ArrowRight) if !vertical => (focused + 1) % count,
            Key::Named(NamedKey::Home) => 0,
            Key::Named(NamedKey::End) => count - 1,
            _ => return false,
        };
        let token = document.nav[index].token.clone();
        self.activate(&token);
        self.focus = Some(token);
        true
    }

    fn view(&self) -> ViewPosition {
        ViewPosition {
            x: self.destination.offset,
            scroll: self.scroll.round(),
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
            self.scroll_target = position;
            if self.scroll == position {
                return;
            }
            self.scroll = position;
            self.graphics.invalidate(layout.content);
            self.accessibility.dirty = true;
            if !self.occluded {
                self.window.request_redraw();
            }
        }
    }

    fn scroll_wheel(&mut self, delta: f32) {
        let Some(layout) = &self.layout else { return };
        if self
            .document
            .as_ref()
            .is_some_and(|document| document.reduced_motion)
        {
            self.scroll_by(delta);
            return;
        }
        if self.scroll_target == self.scroll {
            self.last_frame = MonotonicInstant::now();
        }
        self.scroll_target = (self.scroll_target + delta).clamp(0.0, layout.scroll_limit);
        if self.scroll_target != self.scroll && !self.occluded {
            self.window.request_redraw();
        }
    }

    fn update_hover(&mut self) {
        let hovered = self.pointer.and_then(|point| {
            let (document, layout) = self.document.as_ref().zip(self.layout.as_ref())?;
            let (_, view) = self.presented.filter(|(page, _)| *page == document.page)?;
            layout
                .hit(document, view, point)
                .map(|button| button.token.as_str())
        });
        if self.hover.as_deref() != hovered {
            self.hover = hovered.map(str::to_owned);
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
            .chain(
                layout
                    .heading_actions(document)
                    .map(|(button, _)| (button, None)),
            )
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
            .chain(
                layout
                    .footer_actions(document)
                    .map(|(button, _)| (button, None)),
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
            self.scroll_target = self.scroll_target.min(layout.scroll_limit);
            self.layout = Some(layout);
            self.refresh = true;
        }
        let layout = self.layout.as_ref().expect("layout built before drawing");
        let now = MonotonicInstant::now();
        let elapsed = now
            .saturating_duration_since(self.last_frame)
            .as_seconds_f64() as f32;
        self.last_frame = now;
        // ArcadiaPlus swaps Windows destinations in place while animating the rail.
        let (page_changed, entering) = self.destination.step(
            layout.page_area.w,
            elapsed,
            document.reduced_motion || cfg!(windows),
        );
        let was_scroll = self.scroll.round();
        let remaining = self.scroll_target - self.scroll;
        self.scroll = if document.reduced_motion || remaining.abs() <= 0.25 {
            self.scroll_target
        } else {
            self.scroll_target - remaining * (-25.0 * elapsed.min(0.05)).exp()
        };
        let view = self.view();
        let scrolled = was_scroll != view.scroll;
        let scrolling = self.scroll != self.scroll_target;
        let settled = remaining != 0.0 && !scrolling;
        let (selection_changed, navigating) = self.indicator.step(
            document.selected_destination(),
            self.navigation_drag.and_then(NavigationDrag::preview),
            elapsed,
            document.reduced_motion,
        );
        self.accessibility.dirty |= page_changed || scrolled;
        if self.refresh || settled {
            self.graphics.invalidate(screen);
            self.refresh = false;
        } else {
            if page_changed {
                self.graphics.invalidate(layout.page_area);
            } else if scrolled {
                self.graphics.invalidate(layout.content);
            }
            if selection_changed && let Some(nav) = layout.navigation_damage() {
                self.graphics.invalidate(nav);
            }
        }
        let mut moving = entering || navigating || scrolling;
        let backdrop_scroll = document
            .backdrop
            .as_ref()
            .map_or(0.0, |page| self.destination.saved_scroll(page.page));
        let (chart_document, chart_layout, chart_view) = layout
            .underlay(document, backdrop_scroll)
            .map_or((document, layout, view), |(document, layout, scroll)| {
                (document, layout, ViewPosition { x: 0.0, scroll })
            });
        if let Some(position) = chart_document
            .cards
            .iter()
            .position(|card| card.tone == Tone::Chart)
        {
            let bounds = chart_view.card(chart_layout.cards[position].bounds);
            if bounds.intersection(chart_layout.content).is_some() {
                let feed = self.session.chart.clone();
                let (damage, animating) = self.chart.update(bounds, scale, feed, now);
                if let Some(damage) =
                    damage.and_then(|area| area.intersection(chart_layout.content))
                {
                    self.graphics.invalidate(damage);
                }
                moving |= animating;
            }
        }
        let mut retry = false;
        if self.graphics.pending() {
            let hovered = self
                .pointer
                .and_then(|point| layout.hit(document, view, point))
                .map(|button| button.token.as_str());
            if self.hover.as_deref() != hovered {
                self.hover = hovered.map(str::to_owned);
                self.window.set_cursor(if hovered.is_some() {
                    CursorIcon::Pointer
                } else {
                    CursorIcon::Default
                });
            }
            let interaction = Interaction {
                view,
                backdrop_scroll,
                selection: self.indicator.position(),
                navigation_preview: self.indicator.preview(),
                hover: self.hover.as_deref(),
                pressed: self.pressed.as_deref(),
                focus: self.focus.as_deref(),
            };
            retry = self
                .graphics
                .paint(
                    &mut self.atlas,
                    rgba(document.palette.surface, 1.0),
                    |batch, damage| {
                        screen::paint(
                            batch,
                            &mut self.text,
                            &self.chart,
                            document,
                            layout,
                            &interaction,
                            damage,
                        );
                        self.window.pre_present_notify();
                    },
                )
                .map_err(|error| format!("Canvas presentation failed: {error}"))?;
        }
        if !retry {
            self.presented = Some((document.page, view));
            self.accessibility
                .publish(document, layout, view, self.focus.as_deref());
        }
        if moving || retry {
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
