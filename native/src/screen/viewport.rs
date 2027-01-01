use std::sync::{Arc, Mutex};

use nextjson::NsonSerialize;
use rust_lib_arcadiaplus::clock::MonotonicInstant;

use crate::model::Page;
use crate::presentation::Button;
use crate::renderer::batch::Rect;
use crate::session::Snapshot;

use super::navigation::NavigationDrag;
use super::{Layout, ViewPosition};

#[derive(Default)]
pub(crate) struct Viewport(Mutex<State>);

#[derive(Default)]
struct State {
    snapshot: Option<Arc<Snapshot>>,
    presented: Option<Presented>,
    presented_scrolls: [Option<f32>; Page::ALL.len()],
    gesture: Option<Gesture>,
    scroll: ScrollInput,
    semantics_revision: u64,
}

struct Gesture {
    origin: [f32; 2],
    last_y: f32,
    time: MonotonicInstant,
    velocity_sample: (f32, MonotonicInstant),
    inside_content: bool,
    dragging: bool,
    navigation: Option<NavigationDrag>,
    pressed: Option<String>,
    velocity: f32,
}

#[derive(Default)]
pub(crate) struct ScrollInput {
    pub delta: f32,
    pub velocity: Option<f32>,
    pub ended: bool,
}

pub(crate) struct FrameInput {
    pub snapshot: Arc<Snapshot>,
    pub scroll: ScrollInput,
    pub pressed: Option<String>,
    pub navigation: Option<f32>,
}

#[derive(Clone)]
pub(crate) struct Presented {
    pub snapshot: Arc<Snapshot>,
    pub layout: Arc<Layout>,
    pub scale: f32,
    pub view: ViewPosition,
    pub selection: f32,
}

impl Presented {
    fn hit(&self, point: [f32; 2]) -> Option<&Button> {
        self.layout.hit(&self.snapshot.document, self.view, point)
    }
}

impl Gesture {
    fn update(
        &mut self,
        point: [f32; 2],
        scale: f32,
        now: MonotonicInstant,
        scroll: &mut ScrollInput,
    ) {
        let dx = point[0] - self.origin[0];
        let dy = point[1] - self.origin[1];
        if let Some(navigation) = &mut self.navigation {
            navigation.update(point, scale);
        }
        if dx.abs().max(dy.abs()) > 8.0 * scale {
            self.pressed = None;
            self.dragging |= self.inside_content && dy.abs() >= dx.abs();
        }
        if !self.dragging {
            return;
        }
        let (sample_y, sample_time) = self.velocity_sample;
        let elapsed = now.saturating_duration_since(sample_time).as_seconds_f64() as f32;
        if elapsed >= 0.016 {
            let limit = 3200.0 * scale;
            let speed = ((sample_y - point[1]) / elapsed).clamp(-limit, limit);
            self.velocity = self.velocity * 0.35 + speed * 0.65;
            self.velocity_sample = (point[1], now);
        }
        if point[1] != self.last_y {
            scroll.delta += self.last_y - point[1];
            self.last_y = point[1];
            self.time = now;
        }
    }
}

#[derive(NsonSerialize)]
pub(crate) struct Semantics {
    revision: u64,
    dark: bool,
    surface: u32,
    scroll_back: bool,
    scroll_forward: bool,
    nodes: Vec<Node>,
}

#[derive(NsonSerialize)]
struct Node {
    id: String,
    label: String,
    token: Option<String>,
    enabled: bool,
    selected: bool,
    heading: bool,
    bounds: [f32; 4],
}

impl Viewport {
    pub fn update(&self, snapshot: Snapshot) {
        let mut state = self.0.lock().unwrap_or_else(|error| error.into_inner());
        if state
            .snapshot
            .as_ref()
            .is_some_and(|old| old.document.page != snapshot.document.page)
        {
            state.gesture = None;
            state.scroll = ScrollInput::default();
        }
        state.snapshot = Some(Arc::new(snapshot));
    }

    pub fn frame(&self) -> Option<FrameInput> {
        let mut state = self.0.lock().unwrap_or_else(|error| error.into_inner());
        let snapshot = state.snapshot.clone()?;
        let scroll = std::mem::take(&mut state.scroll);
        let pressed = state
            .gesture
            .as_ref()
            .and_then(|gesture| gesture.pressed.clone());
        let navigation = state
            .gesture
            .as_ref()
            .and_then(|gesture| gesture.navigation?.preview());
        Some(FrameInput {
            snapshot,
            scroll,
            pressed,
            navigation,
        })
    }

    pub fn present(&self, presented: Presented) -> bool {
        let mut state = self.0.lock().unwrap_or_else(|error| error.into_inner());
        let page = presented.snapshot.document.page;
        if state
            .snapshot
            .as_ref()
            .is_some_and(|current| current.document.page != page)
        {
            return false;
        }
        if let Some(index) = page.destination_index() {
            state.presented_scrolls[index] = Some(presented.view.scroll);
        }
        let changed = state.presented.as_ref().is_none_or(|previous| {
            !Arc::ptr_eq(&previous.snapshot, &presented.snapshot)
                || !Arc::ptr_eq(&previous.layout, &presented.layout)
                || previous.view != presented.view
        });
        state.presented = Some(presented);
        if changed {
            state.semantics_revision = state.semantics_revision.wrapping_add(1).max(1);
        }
        changed
    }

    pub fn presented_scroll(&self, page: Page) -> Option<f32> {
        let index = page.destination_index()?;
        self.0
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .presented_scrolls[index]
    }

    pub fn has_action(&self, page: Page, token: &str) -> bool {
        self.0
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .presented
            .as_ref()
            .is_some_and(|frame| {
                frame.snapshot.document.page == page
                    && frame
                        .layout
                        .visible_buttons(&frame.snapshot.document, frame.view)
                        .any(|(button, _)| button.enabled && button.token == token)
            })
    }

    // The hosts send surface pixels. Scroll sends its delta in y, and the two
    // accessibility scroll actions scroll by one viewport in either direction.
    pub fn input(&self, page: Page, kind: i32, point: [f32; 2]) -> Option<String> {
        if !point.iter().all(|value| value.is_finite()) {
            return None;
        }
        let mut guard = self.0.lock().unwrap_or_else(|error| error.into_inner());
        let State {
            snapshot,
            presented,
            gesture,
            scroll,
            ..
        } = &mut *guard;
        let frame = presented.as_ref()?;
        let same_page = frame.snapshot.document.page == page;
        let nav = &frame.snapshot.document.nav;
        let same_strip = !nav.is_empty()
            && snapshot.as_ref().is_some_and(|current| {
                current.document.page == page && current.document.nav.len() == nav.len()
            });
        let now = MonotonicInstant::now();
        match kind {
            0 => {
                let on_strip = same_strip
                    && frame
                        .layout
                        .rail
                        .or(frame.layout.bar)
                        .is_some_and(|rect| rect.contains(point));
                let pressed = if on_strip {
                    nav.iter()
                        .zip(&frame.layout.navigation)
                        .find_map(|(button, rect)| {
                            (button.enabled && rect.contains(point)).then(|| button.token.clone())
                        })
                } else if same_page {
                    frame.hit(point).map(|button| button.token.clone())
                } else {
                    return None;
                };
                scroll.ended |= gesture.as_ref().is_some_and(|gesture| gesture.dragging);
                scroll.velocity = Some(0.0);
                *gesture = Some(Gesture {
                    origin: point,
                    last_y: point[1],
                    time: now,
                    velocity_sample: (point[1], now),
                    inside_content: same_page && !on_strip && frame.layout.content.contains(point),
                    dragging: false,
                    navigation: if on_strip {
                        NavigationDrag::begin(&frame.layout, point, frame.selection)
                    } else {
                        None
                    },
                    pressed,
                    velocity: 0.0,
                });
            }
            1 => {
                gesture.as_mut()?.update(point, frame.scale, now, scroll);
            }
            2 => {
                let mut touch = gesture.take()?;
                touch.update(point, frame.scale, now, scroll);
                if touch.dragging {
                    scroll.ended = true;
                    let recent = now.saturating_duration_since(touch.time).as_millis() < 85;
                    scroll.velocity = Some(if recent { touch.velocity } else { 0.0 });
                    return None;
                }
                if same_strip && let Some(drag) = touch.navigation {
                    if let Some(position) = drag.preview() {
                        return nav
                            .get(position.round() as usize)
                            .filter(|button| button.enabled)
                            .map(|button| button.token.clone());
                    }
                    if !drag.is_tap() {
                        return None;
                    }
                    return touch.pressed.filter(|token| {
                        nav.iter()
                            .zip(&frame.layout.navigation)
                            .any(|(button, rect)| {
                                button.enabled && button.token == *token && rect.contains(point)
                            })
                    });
                }
                if !same_page {
                    return None;
                }
                return touch.pressed.filter(|token| {
                    frame
                        .hit(point)
                        .is_some_and(|button| button.token == *token)
                });
            }
            3 => {
                scroll.ended |= gesture.take().is_some_and(|gesture| gesture.dragging);
                scroll.velocity = Some(0.0);
            }
            4..=6 if same_page => {
                let step = 0.82 * frame.layout.content.h;
                let delta = match kind {
                    5 => step,
                    6 => -step,
                    _ => point[1],
                };
                scroll.delta += delta.clamp(-step, step);
                scroll.velocity = Some(0.0);
            }
            _ => {}
        }
        None
    }

    pub fn semantics_since(&self, previous: u64) -> Option<Semantics> {
        let (frame, revision) = {
            let state = self.0.lock().unwrap_or_else(|error| error.into_inner());
            if state.semantics_revision == previous {
                return None;
            }
            (state.presented.clone()?, state.semantics_revision)
        };
        let doc = &frame.snapshot.document;
        let layout = &frame.layout;
        let mut nodes = Vec::new();
        let mut add = |id: String, rect: Rect, label: String, button: Option<&Button>, heading| {
            nodes.push(Node {
                id,
                label,
                token: button.map(|button| button.token.clone()),
                enabled: button.is_none_or(|button| button.enabled),
                selected: button.is_some_and(|button| button.selected),
                heading,
                bounds: [rect.x, rect.y, rect.right(), rect.bottom()],
            });
        };
        add(
            "heading".into(),
            frame.view.chrome(layout.heading),
            layout.heading_text(doc).into(),
            None,
            true,
        );
        for (index, (button, rect)) in layout.heading_actions(doc).enumerate() {
            add(
                format!("heading/{index}"),
                frame.view.chrome(rect),
                button.label.clone(),
                Some(button),
                false,
            );
        }
        for (card, geom) in doc.cards.iter().zip(&layout.cards) {
            let Some(rect) = layout.visible_card(frame.view, geom.bounds) else {
                continue;
            };
            let label = card.accessible_label();
            if !label.is_empty() {
                add(format!("card/{}", card.id), rect, label, None, false);
            }
            for (index, (button, rect)) in card.buttons.iter().zip(&geom.buttons).enumerate() {
                if let Some(rect) = layout.visible_card(frame.view, *rect) {
                    add(
                        format!("card/{}/{index}", card.id),
                        rect,
                        button.label.clone(),
                        Some(button),
                        false,
                    );
                }
            }
        }
        for (index, (button, rect)) in layout.footer_actions(doc).enumerate() {
            add(
                format!("footer/{index}"),
                frame.view.chrome(rect),
                button.label.clone(),
                Some(button),
                false,
            );
        }
        for (index, (button, &rect)) in doc.nav.iter().zip(&layout.navigation).enumerate() {
            add(
                format!("navigation/{index}"),
                rect,
                button.label.clone(),
                Some(button),
                false,
            );
        }
        Some(Semantics {
            revision,
            dark: doc.dark,
            surface: doc.palette.surface,
            scroll_back: frame.view.scroll > 0.0,
            scroll_forward: frame.view.scroll < layout.scroll_limit,
            nodes,
        })
    }
}
