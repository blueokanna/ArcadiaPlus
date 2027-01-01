use std::sync::{Arc, Mutex};

use rust_lib_arcadiaplus::clock::MonotonicInstant;
use serde::Serialize;

use crate::model::Page;
use crate::presentation::Button;
use crate::renderer::batch::Rect;
use crate::session::Snapshot;

use super::Layout;

#[derive(Default)]
pub(crate) struct Viewport(Mutex<State>);

#[derive(Default)]
struct State {
    snapshot: Option<Arc<Snapshot>>,
    presented: Option<Presented>,
    gesture: Option<Gesture>,
    scroll: ScrollInput,
}

struct Gesture {
    origin: [f32; 2],
    last_y: f32,
    time: MonotonicInstant,
    inside_content: bool,
    dragging: bool,
    pressed: Option<String>,
    velocity: f32,
}

#[derive(Default)]
pub(crate) struct ScrollInput {
    pub delta: f32,
    pub velocity: Option<f32>,
}

pub(crate) struct Presented {
    pub snapshot: Arc<Snapshot>,
    pub layout: Arc<Layout>,
    pub scale: f32,
    pub scroll: f32,
}

impl Presented {
    fn hit(&self, point: [f32; 2]) -> Option<&Button> {
        self.layout.visible_buttons(&self.snapshot.document, self.scroll)
            .find(|(button, rect)| button.enabled && rect.contains(point))
            .map(|(button, _)| button)
    }
}

#[derive(Serialize)]
pub(crate) struct Semantics {
    dark: bool,
    surface: u32,
    scroll_back: bool,
    scroll_forward: bool,
    nodes: Vec<Node>,
}

#[derive(Serialize)]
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
        if state.snapshot.as_ref().is_some_and(|old| old.document.page != snapshot.document.page) {
            state.gesture = None;
            state.scroll = ScrollInput::default();
        }
        state.snapshot = Some(Arc::new(snapshot));
    }

    pub fn frame(&self) -> Option<(Arc<Snapshot>, ScrollInput, Option<String>)> {
        let mut state = self.0.lock().unwrap_or_else(|error| error.into_inner());
        let snapshot = state.snapshot.clone()?;
        let scroll = std::mem::take(&mut state.scroll);
        let pressed = state.gesture.as_ref().and_then(|gesture| gesture.pressed.clone());
        Some((snapshot, scroll, pressed))
    }

    pub fn present(&self, presented: Presented) -> bool {
        let mut state = self.0.lock().unwrap_or_else(|error| error.into_inner());
        let changed = state.presented.as_ref().is_none_or(|previous| {
            !Arc::ptr_eq(&previous.snapshot, &presented.snapshot)
                || !Arc::ptr_eq(&previous.layout, &presented.layout)
                || previous.scroll != presented.scroll
        });
        state.presented = Some(presented);
        changed
    }

    pub fn has_action(&self, page: Page, token: &str) -> bool {
        self.0.lock().unwrap_or_else(|error| error.into_inner()).presented.as_ref()
            .is_some_and(|frame| frame.snapshot.document.page == page
                && frame.layout.visible_buttons(&frame.snapshot.document, frame.scroll)
                    .any(|(button, _)| button.enabled && button.token == token))
    }

    // The hosts send surface pixels. Scroll sends its delta in y, and the two
    // accessibility scroll actions scroll by one viewport in either direction.
    pub fn input(&self, page: Page, kind: i32, point: [f32; 2]) -> Option<String> {
        if !point.iter().all(|value| value.is_finite()) {
            return None;
        }
        let mut guard = self.0.lock().unwrap_or_else(|error| error.into_inner());
        let State { presented, gesture, scroll, .. } = &mut *guard;
        let frame = presented.as_ref().filter(|frame| frame.snapshot.document.page == page)?;
        let now = MonotonicInstant::now();
        match kind {
            0 => {
                scroll.velocity = Some(0.0);
                *gesture = Some(Gesture {
                    origin: point,
                    last_y: point[1],
                    time: now,
                    inside_content: frame.layout.content.contains(point),
                    dragging: false,
                    pressed: frame.hit(point).map(|button| button.token.clone()),
                    velocity: 0.0,
                });
            }
            1 => {
                let touch = gesture.as_mut()?;
                let [dx, dy] = [point[0] - touch.origin[0], point[1] - touch.origin[1]];
                if dx.abs().max(dy.abs()) > 8.0 * frame.scale {
                    touch.pressed = None;
                    touch.dragging |= touch.inside_content && dy.abs() >= dx.abs();
                }
                if touch.dragging {
                    let delta = touch.last_y - point[1];
                    let elapsed = now.saturating_duration_since(touch.time).as_seconds_f64() as f32;
                    let limit = 3200.0 * frame.scale;
                    let speed = (delta / elapsed.max(0.004)).clamp(-limit, limit);
                    touch.velocity = touch.velocity * 0.35 + speed * 0.65;
                    scroll.delta += delta;
                    touch.last_y = point[1];
                    touch.time = now;
                }
            }
            2 => {
                let touch = gesture.take()?;
                if touch.dragging && now.saturating_duration_since(touch.time).as_millis() < 85 {
                    scroll.velocity = Some(touch.velocity);
                }
                return touch.pressed.filter(|token| frame.hit(point).is_some_and(|button| button.token == *token));
            }
            3 => {
                *gesture = None;
                scroll.velocity = Some(0.0);
            }
            4..=6 => {
                let step = 0.82 * frame.layout.content.h;
                let delta = match kind { 5 => step, 6 => -step, _ => point[1] };
                scroll.delta += delta.clamp(-step, step);
                scroll.velocity = Some(0.0);
            }
            _ => {}
        }
        None
    }

    pub fn semantics(&self) -> Option<Semantics> {
        let state = self.0.lock().unwrap_or_else(|error| error.into_inner());
        let frame = state.presented.as_ref()?;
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
        add("heading".into(), layout.heading, layout.heading_text(doc).into(), None, true);
        for (index, (button, rect)) in layout.heading_actions(doc).enumerate() {
            add(format!("heading/{index}"), rect, button.label.clone(), Some(button), false);
        }
        for (card, geom) in doc.cards.iter().zip(&layout.cards) {
            if let Some(rect) = geom.bounds.offset(0.0, -frame.scroll).intersection(layout.content) {
                let label = std::iter::once(card.title.as_str())
                    .chain(card.lines.iter().map(String::as_str))
                    .filter(|line| !line.is_empty()).collect::<Vec<_>>().join(". ");
                if !label.is_empty() {
                    add(format!("card/{}", card.id), rect, label, None, false);
                }
            }
            for (index, (button, rect)) in card.buttons.iter().zip(&geom.buttons).enumerate() {
                if let Some(rect) = rect.offset(0.0, -frame.scroll).intersection(layout.content) {
                    add(format!("card/{}/{index}", card.id), rect, button.label.clone(), Some(button), false);
                }
            }
        }
        for (index, (button, &rect)) in doc.nav.iter().zip(&layout.navigation).enumerate() {
            add(format!("navigation/{index}"), rect, button.label.clone(), Some(button), false);
        }
        Some(Semantics {
            dark: doc.dark,
            surface: doc.palette.surface,
            scroll_back: frame.scroll > 0.0,
            scroll_forward: frame.scroll < layout.scroll_limit,
            nodes,
        })
    }
}
