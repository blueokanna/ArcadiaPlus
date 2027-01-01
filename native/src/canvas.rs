use std::sync::Arc;

use ash::vk;
use rust_lib_arcadiaplus::clock::MonotonicInstant;

use crate::model::Page;
use crate::presentation::Tone;
use crate::renderer::Graphics;
use crate::renderer::batch::{Batch, MAX_GLYPH_PIXELS, MAX_SHAPES, Rect, rgba};
use crate::renderer::chart::Chart;
use crate::renderer::motion::Spring;
use crate::renderer::surface::Target;
use crate::renderer::text::Text;
use crate::screen::viewport::{Presented, Viewport};
use crate::screen::{self, Interaction, Layout};
use crate::session::Snapshot;

pub const FRAME_AGAIN: i32 = 1;
pub const FRAME_SEMANTICS: i32 = 2;

pub struct Canvas {
    graphics: Option<Graphics>,
    chart: Chart,
    text: Option<Text>,
    batch: Batch,
    viewport: Arc<Viewport>,
    target: Target,
    layout: Option<Arc<Layout>>,
    snapshot: Option<Arc<Snapshot>>,
    area: Rect,
    scale: f32,
    scroll: f32,
    home_scroll: f32,
    velocity: f32,
    entry: Spring,
    selection: Spring,
    last_frame: MonotonicInstant,
    pressed: Option<String>,
    recoveries: u8,
}

impl Canvas {
    /// The host retains the platform surface until this canvas has been dropped.
    pub unsafe fn new(viewport: Arc<Viewport>, target: Target) -> Self {
        Self {
            graphics: None,
            chart: Chart::new(),
            text: None,
            batch: Batch::default(),
            viewport,
            target,
            layout: None,
            snapshot: None,
            area: Rect::default(),
            scale: 1.0,
            scroll: 0.0,
            home_scroll: 0.0,
            velocity: 0.0,
            entry: Spring::at(1.0),
            selection: Spring::default(),
            last_frame: MonotonicInstant::now(),
            pressed: None,
            recoveries: 0,
        }
    }

    pub fn suspend(&mut self) {
        self.graphics = None;
        self.velocity = 0.0;
    }

    pub fn frame(&mut self, dimensions: [u32; 2], scale: f32, insets: [f32; 4]) -> Result<i32, String> {
        if dimensions.contains(&0) {
            return Ok(0);
        }
        let Some((snapshot, scroll_input, pressed)) = self.viewport.frame() else {
            return Ok(0);
        };
        if self.graphics.is_none() {
            self.graphics = Some(unsafe { Graphics::open(self.target, [MAX_SHAPES, MAX_GLYPH_PIXELS]) }?);
        }
        let graphics = self.graphics.as_mut().expect("graphics initialized before painting");
        let [width, height] = match graphics.prepare(dimensions) {
            Ok(Some(size)) => size,
            Ok(None) => return Ok(FRAME_AGAIN),
            Err(error) => return self.recover(error),
        };
        let screen = Rect::new(0.0, 0.0, width as f32, height as f32);
        let [left, top, right, bottom] = insets.map(|value| value.max(0.0));
        let requested = Rect::new(left, top, screen.w - left - right, screen.h - top - bottom);
        let Some(area) = screen.intersection(requested) else { return Ok(0); };
        let scale = if scale.is_finite() { scale.clamp(0.5, 8.0) } else { 1.0 };
        let document = &snapshot.document;
        let old_page = self.snapshot.as_ref().map(|old| old.document.page);
        if let Some(old_page) = old_page.filter(|&old_page| old_page != document.page) {
            if old_page == Page::Overview {
                self.home_scroll = self.scroll;
            }
            (self.scroll, self.entry) = if document.page == Page::Overview {
                (self.home_scroll, Spring::at(1.0))
            } else {
                (0.0, Spring::default())
            };
            self.velocity = 0.0;
        }
        let text = self.text.get_or_insert_with(Text::new);
        let needs_layout = self.area != area || self.scale != scale || self.snapshot.as_ref()
            .is_none_or(|old| !Arc::ptr_eq(old, &snapshot) && !old.document.same_layout(document));
        if needs_layout {
            self.layout = Some(Arc::new(Layout::build(document, text, area, scale)?));
            self.area = area;
            self.scale = scale;
            graphics.invalidate(screen);
        }
        let layout = self.layout.as_ref().expect("layout initialized before painting");
        self.snapshot = Some(snapshot.clone());
        let now = MonotonicInstant::now();
        let elapsed = (now.saturating_duration_since(self.last_frame).as_seconds_f64() as f32).min(0.05);
        self.last_frame = now;
        let reduced = document.reduced_motion;
        let previous_entry = self.entry.value;
        let previous_selection = self.selection.value;
        let previous_scroll = self.scroll;
        let selected = document.nav.iter().position(|button| button.selected).unwrap_or(0) as f32;
        let mut moving = self.entry.step(1.0, elapsed, 20.0, reduced);
        moving |= self.selection.step(selected, elapsed, 22.0, reduced || old_page.is_none());

        self.velocity = if reduced { 0.0 } else { scroll_input.velocity.unwrap_or(self.velocity) };
        let decay = (-7.0 * elapsed).exp();
        let wanted = self.scroll + scroll_input.delta + self.velocity * (1.0 - decay) / 7.0;
        self.scroll = wanted.clamp(0.0, layout.scroll_limit);
        self.velocity *= decay;
        if self.scroll != wanted || self.velocity.abs() < 14.0 * scale {
            self.velocity = 0.0;
        }
        moving |= self.velocity != 0.0;
        let scroll = self.scroll - (1.0 - self.entry.value).clamp(0.0, 1.0) * 12.0 * scale;
        if previous_scroll != self.scroll || previous_entry != self.entry.value {
            graphics.invalidate(layout.content);
        }
        if previous_selection != self.selection.value && let Some(nav) = layout.rail.or(layout.bar) {
            graphics.invalidate(nav.padded(2.0 * scale));
        }
        if self.pressed != pressed {
            for (button, rect) in layout.visible_buttons(document, scroll) {
                if [self.pressed.as_deref(), pressed.as_deref()].contains(&Some(&button.token)) {
                    graphics.invalidate(rect.padded(2.0 * scale));
                }
            }
            self.pressed = pressed;
        }
        if let Some(index) = document.cards.iter().position(|card| card.tone == Tone::Chart) {
            let bounds = layout.cards[index].bounds.offset(0.0, -scroll);
            if bounds.intersection(layout.content).is_some() {
                let (damage, animating) = self.chart.update(bounds, scale, snapshot.chart.clone(), now);
                if let Some(damage) = damage.and_then(|rect| rect.intersection(layout.content)) {
                    graphics.invalidate(damage);
                }
                moving |= animating;
            }
        }

        if !graphics.pending() {
            return Ok(i32::from(moving));
        }
        self.batch.clear();
        screen::paint(&mut self.batch, text, &self.chart, document, layout, &Interaction {
            scroll,
            selection: self.selection.value,
            pressed: self.pressed.as_deref(),
            ..Interaction::default()
        });
        match graphics.paint(&self.batch, rgba(document.palette.surface, 1.0)) {
            Ok(true) => Ok(FRAME_AGAIN),
            Ok(false) => {
                self.recoveries = 0;
                let semantics = self.viewport.present(Presented { snapshot, layout: layout.clone(), scale, scroll });
                Ok(i32::from(moving) | if semantics { FRAME_SEMANTICS } else { 0 })
            }
            Err(error) => self.recover(error),
        }
    }

    fn recover(&mut self, error: vk::Result) -> Result<i32, String> {
        if matches!(error, vk::Result::ERROR_SURFACE_LOST_KHR | vk::Result::ERROR_DEVICE_LOST) && self.recoveries < 2 {
            self.recoveries += 1;
            log::warn!("Reopening the Vulkan surface after {error}");
            self.suspend();
            Ok(FRAME_AGAIN)
        } else {
            Err(format!("Render the Vulkan surface: {error}"))
        }
    }
}
