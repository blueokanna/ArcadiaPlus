use crate::model::Page;
use crate::renderer::batch::Rect;
use crate::renderer::motion::Spring;

use super::Layout;

#[derive(Clone, Copy)]
enum DragState {
    Pending,
    Tracking(f32),
    Rejected,
}

#[derive(Clone, Copy)]
pub(crate) struct NavigationDrag {
    start: [f32; 2],
    axis: usize,
    first: f32,
    step: f32,
    last: f32,
    grab: f32,
    state: DragState,
}

impl NavigationDrag {
    pub fn begin(layout: &Layout, point: [f32; 2], selected: f32) -> Option<Self> {
        if !layout.navigation.iter().any(|cell| cell.contains(point)) {
            return None;
        }
        Self::from_cells(&layout.navigation, layout.rail.is_some(), point, selected)
    }

    fn from_cells(cells: &[Rect], vertical: bool, point: [f32; 2], selected: f32) -> Option<Self> {
        let axis = usize::from(vertical);
        let center = |cell: &Rect| [cell.x + cell.w * 0.5, cell.y + cell.h * 0.5][axis];
        let first = center(cells.first()?);
        let step = center(cells.get(1)?) - first;
        if step <= 0.0 {
            return None;
        }
        let grab = selected - (point[axis] - first) / step;
        Some(Self {
            start: point,
            axis,
            first,
            step,
            last: (cells.len() - 1) as f32,
            grab: if grab.abs() <= 0.5 { grab } else { 0.0 },
            state: DragState::Pending,
        })
    }

    pub fn update(&mut self, point: [f32; 2], scale: f32) {
        if matches!(self.state, DragState::Pending) {
            let along = (point[self.axis] - self.start[self.axis]).abs();
            let across = (point[1 - self.axis] - self.start[1 - self.axis]).abs();
            if along.max(across) <= 8.0 * scale {
                return;
            }
            if across > along {
                self.state = DragState::Rejected;
            }
        }
        if !matches!(self.state, DragState::Rejected) {
            let finger = (point[self.axis] - self.first) / self.step;
            self.state = DragState::Tracking((finger + self.grab).clamp(0.0, self.last));
        }
    }

    pub fn preview(self) -> Option<f32> {
        match self.state {
            DragState::Tracking(position) => Some(position),
            _ => None,
        }
    }

    pub fn is_tap(self) -> bool {
        matches!(self.state, DragState::Pending)
    }
}

#[derive(Default)]
pub(crate) struct Indicator {
    spring: Spring,
    preview: Option<usize>,
}

impl Indicator {
    pub fn position(&self) -> f32 {
        self.spring.value.clamp(0.0, (Page::ALL.len() - 1) as f32)
    }

    pub fn preview(&self) -> Option<usize> {
        self.preview
    }

    pub fn step(
        &mut self,
        destination: usize,
        drag: Option<f32>,
        elapsed: f32,
        reduced: bool,
    ) -> (bool, bool) {
        let previous = (self.position(), self.preview);
        self.preview = drag.map(|position| position.round() as usize);
        let moving = if let Some(position) = drag {
            self.spring = Spring::at(position);
            false
        } else {
            self.spring.step(destination as f32, elapsed, 30.0, reduced)
        };
        (previous != (self.position(), self.preview), moving)
    }
}

pub(crate) struct DestinationMotion {
    scrolls: [f32; Page::ALL.len()],
    entry: Spring,
    direction: f32,
    pub offset: f32,
}

impl Default for DestinationMotion {
    fn default() -> Self {
        Self {
            scrolls: Default::default(),
            entry: Spring::at(1.0),
            direction: 0.0,
            offset: 0.0,
        }
    }
}

impl DestinationMotion {
    pub fn switch(&mut self, previous: Page, destination: Page, scroll: f32) -> f32 {
        if let Some(index) = previous.destination_index() {
            self.scrolls[index] = scroll;
        }
        let destination = destination.destination_index();
        self.direction = previous
            .destination_index()
            .zip(destination)
            .map_or(0.0, |(from, to)| if to > from { 1.0 } else { -1.0 });
        self.entry = Spring::at(if self.direction == 0.0 { 1.0 } else { 0.0 });
        destination.map_or(0.0, |index| self.scrolls[index])
    }

    pub fn saved_scroll(&self, page: Page) -> f32 {
        page.destination_index()
            .map_or(0.0, |index| self.scrolls[index])
    }

    pub fn step(&mut self, width: f32, elapsed: f32, reduced: bool) -> (bool, bool) {
        let moving = self.entry.step(1.0, elapsed, 27.0, reduced);
        let old = self.offset;
        self.offset = (self.direction * width * 0.035 * (1.0 - self.entry.value)).round();
        (old != self.offset, moving)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn navigation_drag_tracks_the_strip_and_settles_at_the_committed_destination() {
        let cells = [0.0, 80.0, 160.0].map(|x| Rect::new(x, 550.0, 80.0, 60.0));
        let mut drag = NavigationDrag::from_cells(&cells, false, [42.0, 575.0], 0.0).unwrap();
        drag.update([155.0, 578.0], 1.0);
        let position = drag.preview().unwrap();
        assert!((position - 1.4125).abs() < 0.0001);
        let mut indicator = Indicator::default();
        assert_eq!(
            indicator.step(0, Some(position), 0.01, false),
            (true, false)
        );
        assert_eq!(indicator.preview(), Some(1));
        for _ in 0..100 {
            indicator.step(1, None, 1.0 / 120.0, false);
        }
        assert_eq!(indicator.position(), 1.0);
        assert_eq!(indicator.preview(), None);

        let mut rejected = NavigationDrag::from_cells(&cells, false, [42.0, 575.0], 0.0).unwrap();
        rejected.update([42.0, 590.0], 1.0);
        rejected.update([112.0, 590.0], 1.0);
        assert!(!rejected.is_tap());
        assert_eq!(rejected.preview(), None);
    }

    #[test]
    fn destination_offsets_reverse_direction_and_restore_scroll() {
        let mut motion = DestinationMotion::default();
        assert_eq!(motion.switch(Page::Overview, Page::Profiles, 271.0), 0.0);
        motion.step(400.0, 0.0, false);
        assert_eq!(motion.offset, 14.0);
        assert_eq!(motion.switch(Page::Profiles, Page::Overview, 56.0), 271.0);
        motion.step(400.0, 0.0, false);
        assert_eq!(motion.offset, -14.0);
        assert_eq!(motion.step(400.0, 0.0, true), (true, false));
        assert_eq!(motion.offset, 0.0);
        assert_eq!(motion.switch(Page::Overview, Page::Profiles, 121.0), 56.0);
    }
}
