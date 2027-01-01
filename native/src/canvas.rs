use std::sync::Arc;

use ash::vk;
use rust_lib_arcadiaplus::clock::MonotonicInstant;

use crate::presentation::Tone;
use crate::renderer::Graphics;
use crate::renderer::batch::{Atlas, Rect, rgba};
use crate::renderer::chart::Chart;
use crate::renderer::surface::Target;
use crate::renderer::text::Text;
use crate::screen::navigation::{DestinationMotion, Indicator};
use crate::screen::viewport::{FrameInput, Presented, Viewport};
use crate::screen::{self, Interaction, Layout, ViewPosition};
use crate::session::Snapshot;

pub const FRAME_AGAIN: i32 = 1;
pub const FRAME_SEMANTICS: i32 = 2;

pub struct Canvas {
    graphics: Option<Graphics>,
    chart: Chart,
    text: Option<Text>,
    atlas: Atlas,
    viewport: Arc<Viewport>,
    target: Target,
    layout: Option<Arc<Layout>>,
    snapshot: Option<Arc<Snapshot>>,
    area: Rect,
    scale: f32,
    scroll: f32,
    velocity: f32,
    destination: DestinationMotion,
    selection: Indicator,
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
            atlas: Atlas::default(),
            viewport,
            target,
            layout: None,
            snapshot: None,
            area: Rect::default(),
            scale: 1.0,
            scroll: 0.0,
            velocity: 0.0,
            destination: DestinationMotion::default(),
            selection: Indicator::default(),
            last_frame: MonotonicInstant::now(),
            pressed: None,
            recoveries: 0,
        }
    }

    pub fn suspend(&mut self) {
        self.graphics = None;
        self.velocity = 0.0;
    }

    pub fn frame(
        &mut self,
        dimensions: [u32; 2],
        scale: f32,
        insets: [f32; 4],
    ) -> Result<i32, String> {
        if dimensions.contains(&0) {
            return Ok(0);
        }
        if self.graphics.is_none() {
            self.graphics = Some(unsafe { Graphics::open(self.target) }?);
        }
        let graphics = self
            .graphics
            .as_mut()
            .expect("graphics initialized before painting");
        let [width, height] = match graphics.prepare(dimensions) {
            Ok(Some(size)) => size,
            Ok(None) => return Ok(FRAME_AGAIN),
            Err(error) => return self.recover(error),
        };
        let screen = Rect::new(0.0, 0.0, width as f32, height as f32);
        let [left, top, right, bottom] = insets.map(|value| value.max(0.0));
        let requested = Rect::new(left, top, screen.w - left - right, screen.h - top - bottom);
        let Some(area) = screen.intersection(requested) else {
            return Ok(0);
        };
        let Some(FrameInput {
            snapshot,
            scroll: scroll_input,
            pressed,
            navigation,
        }) = self.viewport.frame()
        else {
            return Ok(0);
        };
        let scale = if scale.is_finite() {
            scale.clamp(0.5, 8.0)
        } else {
            1.0
        };
        let document = &snapshot.document;
        let old_page = self.snapshot.as_ref().map(|old| old.document.page);
        let now = MonotonicInstant::now();
        if let Some(old) = old_page.filter(|&old| old != document.page) {
            let presented = self
                .viewport
                .presented_scroll(old)
                .unwrap_or_else(|| self.destination.saved_scroll(old));
            let restored = self.destination.switch(old, document.page, presented);
            self.scroll = self
                .viewport
                .presented_scroll(document.page)
                .unwrap_or(restored);
            self.velocity = 0.0;
            self.last_frame = now;
        } else if old_page.is_none() {
            self.scroll = self.viewport.presented_scroll(document.page).unwrap_or(0.0);
        }
        let backdrop_scroll = document
            .backdrop
            .as_ref()
            .map_or(0.0, |page| self.destination.saved_scroll(page.page));
        let previous_view = ViewPosition {
            x: self.destination.offset,
            scroll: self.scroll.round(),
        };
        let text = self.text.get_or_insert_with(Text::new);
        let needs_layout = self.area != area
            || self.scale != scale
            || self.snapshot.as_ref().is_none_or(|old| {
                !Arc::ptr_eq(old, &snapshot) && !old.document.same_layout(document)
            });
        if needs_layout {
            self.layout = Some(Arc::new(Layout::build(document, text, area, scale)?));
            self.area = area;
            self.scale = scale;
            graphics.invalidate(screen);
        } else if let Some(damage) = self
            .layout
            .as_ref()
            .zip(self.snapshot.as_ref())
            .filter(|(_, previous)| !Arc::ptr_eq(previous, &snapshot))
            .and_then(|(layout, previous)| {
                layout.changed_cards(&previous.document, document, previous_view, backdrop_scroll)
            })
        {
            graphics.invalidate(damage);
        }
        let layout = self
            .layout
            .as_ref()
            .expect("layout initialized before painting");
        self.snapshot = Some(snapshot.clone());
        let elapsed = (now
            .saturating_duration_since(self.last_frame)
            .as_seconds_f64() as f32)
            .min(0.05);
        self.last_frame = now;
        let reduced = document.reduced_motion;
        let (page_changed, entering) = self.destination.step(layout.page_area.w, elapsed, reduced);
        let (selection_changed, navigating) = self.selection.step(
            document.selected_destination(),
            navigation,
            elapsed,
            reduced || old_page.is_none(),
        );
        let mut moving = entering || navigating;

        let was_flinging = self.velocity != 0.0;
        self.velocity = if reduced {
            0.0
        } else {
            scroll_input.velocity.unwrap_or(self.velocity)
        };
        let decay = (-7.0 * elapsed).exp();
        let wanted = self.scroll + scroll_input.delta + self.velocity * (1.0 - decay) / 7.0;
        self.scroll = wanted.clamp(0.0, layout.scroll_limit);
        self.velocity *= decay;
        if self.scroll != wanted || self.velocity.abs() < 14.0 * scale {
            self.velocity = 0.0;
        }
        moving |= self.velocity != 0.0;
        let view = ViewPosition {
            x: self.destination.offset,
            scroll: self.scroll.round(),
        };
        if self.velocity == 0.0 && (was_flinging || scroll_input.ended) {
            // Publish the settled view as a complete frame even if it rounds to
            // the same scroll position as the last frame of the fling.
            graphics.invalidate(screen);
        } else if page_changed {
            graphics.invalidate(layout.page_area);
        } else if previous_view.scroll != view.scroll {
            graphics.invalidate(layout.content);
        }
        if selection_changed && let Some(nav) = layout.navigation_damage() {
            graphics.invalidate(nav);
        }
        if self.pressed != pressed {
            for (button, rect) in layout.visible_buttons(document, view) {
                if [self.pressed.as_deref(), pressed.as_deref()].contains(&Some(&button.token)) {
                    graphics.invalidate(rect.padded(2.0 * scale));
                }
            }
            self.pressed = pressed;
        }
        let (chart_document, chart_layout, chart_view) =
            layout.underlay(document, backdrop_scroll).map_or(
                (document, layout.as_ref(), view),
                |(document, layout, scroll)| (document, layout, ViewPosition { x: 0.0, scroll }),
            );
        if let Some(index) = chart_document
            .cards
            .iter()
            .position(|card| card.tone == Tone::Chart)
        {
            let bounds = chart_view.card(chart_layout.cards[index].bounds);
            if bounds.intersection(chart_layout.content).is_some() {
                let (damage, animating) =
                    self.chart
                        .update(bounds, scale, snapshot.chart.clone(), now);
                if let Some(damage) =
                    damage.and_then(|rect| rect.intersection(chart_layout.content))
                {
                    graphics.invalidate(damage);
                }
                moving |= animating;
            }
        }

        if !graphics.pending() {
            return Ok(i32::from(moving));
        }
        let interaction = Interaction {
            view,
            backdrop_scroll,
            selection: self.selection.position(),
            navigation_preview: self.selection.preview(),
            pressed: self.pressed.as_deref(),
            ..Interaction::default()
        };
        match graphics.paint(
            &mut self.atlas,
            rgba(document.palette.surface, 1.0),
            |batch, damage| {
                screen::paint(
                    batch,
                    text,
                    &self.chart,
                    document,
                    layout,
                    &interaction,
                    damage,
                );
            },
        ) {
            Ok(true) => Ok(FRAME_AGAIN),
            Ok(false) => {
                self.recoveries = 0;
                let semantics = self.viewport.present(Presented {
                    snapshot,
                    layout: layout.clone(),
                    scale,
                    view,
                    selection: self.selection.position(),
                });
                Ok(i32::from(moving) | if semantics { FRAME_SEMANTICS } else { 0 })
            }
            Err(error) => self.recover(error),
        }
    }

    fn recover(&mut self, error: vk::Result) -> Result<i32, String> {
        if matches!(
            error,
            vk::Result::ERROR_SURFACE_LOST_KHR | vk::Result::ERROR_DEVICE_LOST
        ) && self.recoveries < 2
        {
            self.recoveries += 1;
            log::warn!("Reopening the Vulkan surface after {error}");
            self.suspend();
            Ok(FRAME_AGAIN)
        } else {
            Err(format!("Render the Vulkan surface: {error}"))
        }
    }
}
