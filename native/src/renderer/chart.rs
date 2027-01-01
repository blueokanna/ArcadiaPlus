use rust_lib_arcadiaplus::clock::MonotonicInstant;
use serde::Serialize;
use tzcraft::Duration;

use crate::appearance::Colors;
use crate::presentation::TrafficLabels;
use crate::session::{ChartData, HISTORY};

use super::batch::{Batch, Rect, rgba};
use super::motion::Spring;
use super::text::{Text, TextStyle};

#[derive(Debug, Serialize)]
pub struct ChartLayout {
    pub inline_min_width: u16,
    pub inline_height: u16,
    pub stacked_height: u16,
}

pub const LAYOUT: ChartLayout = ChartLayout {
    inline_min_width: 280,
    inline_height: 176,
    stacked_height: 296,
};

impl ChartLayout {
    fn is_inline(&self, width: f32, scale: f32) -> bool {
        width >= f32::from(self.inline_min_width) * scale
    }

    pub fn height(&self, width: f32, scale: f32) -> f32 {
        let height = if self.is_inline(width, scale) {
            self.inline_height
        } else {
            self.stacked_height
        };
        f32::from(height) * scale
    }
}

const INSET: f32 = 14.0;
const GAP: f32 = 8.0;
const PANEL_TOP: f32 = 43.0;
const PANEL_HEIGHT: f32 = 98.0;

pub struct Chart {
    panels: [Rect; 2],
    bounds: Rect,
    scale: f32,
    data: ChartData,
    curves: [[Spring; HISTORY]; 2],
    target: [[f32; HISTORY]; 2],
    labels: TrafficLabels,
    last_frame: Option<MonotonicInstant>,
}

impl Chart {
    pub fn new() -> Self {
        let data = ChartData::default();
        let labels = TrafficLabels::new(&data);
        Self {
            panels: [Rect::default(); 2],
            bounds: Rect::default(),
            scale: 1.0,
            data,
            curves: [[Spring::default(); HISTORY]; 2],
            target: [[0.0; HISTORY]; 2],
            labels,
            last_frame: None,
        }
    }

    pub fn update(
        &mut self,
        bounds: Rect,
        scale: f32,
        data: ChartData,
        now: MonotonicInstant,
    ) -> (Option<Rect>, bool) {
        let scale = scale.clamp(0.5, 8.0);
        let geometry_changed =
            self.scale != scale || self.bounds.w != bounds.w || self.bounds.h != bounds.h;
        let theme_changed = self.data.dark != data.dark || self.data.language != data.language;
        let metrics_changed = self.data.speed != data.speed
            || self.data.totals != data.totals
            || self.data.route_totals != data.route_totals;
        if geometry_changed {
            let inset = INSET * scale;
            let gap = GAP * scale;
            let available = (bounds.w - 2.0 * inset).max(0.0);
            let height = PANEL_HEIGHT * scale;
            let inline = LAYOUT.is_inline(bounds.w, scale);
            let width = if inline {
                (available - gap) * 0.5
            } else {
                available
            };
            let first = Rect::new(inset, PANEL_TOP * scale, width, height);
            let last = if inline {
                first.offset(width + gap, 0.0)
            } else {
                first.offset(0.0, height + gap)
            };
            self.panels = [first, last];
        }
        if metrics_changed || self.data.language != data.language {
            self.labels = TrafficLabels::new(&data);
        }
        if self.last_frame.is_none() || self.data.samples != data.samples {
            for series in 0..2 {
                let maximum = data
                    .samples
                    .iter()
                    .map(|point| point[series])
                    .max()
                    .unwrap_or(1)
                    .max(1) as f64;
                self.target[series] = data
                    .samples
                    .map(|point| (point[series] as f64 / maximum) as f32);
            }
        }
        let previous = self.last_frame.replace(now);
        let elapsed = previous.map_or(1.0, |previous| {
            now.saturating_duration_since(previous)
                .min(Duration::from_millis(35))
                .as_seconds_f64() as f32
        });
        let mut moving = false;
        let mut plot_dirty = false;
        for (curve, target) in self.curves.iter_mut().zip(self.target) {
            for (point, target) in curve.iter_mut().zip(target) {
                let before = point.value;
                moving |= point.step(target, elapsed, 21.0, data.reduced);
                plot_dirty |= before != point.value;
            }
        }
        self.data = data;
        self.bounds = bounds;
        self.scale = scale;
        let damage = if geometry_changed || theme_changed || metrics_changed || previous.is_none() {
            Some(bounds)
        } else if plot_dirty {
            let first = self.plot(self.panels[0]);
            let last = self.plot(self.panels[1]);
            Some(
                first
                    .union(last)
                    .padded(3.0 * scale)
                    .offset(bounds.x, bounds.y),
            )
        } else {
            None
        };
        (damage, moving)
    }

    fn plot(&self, panel: Rect) -> Rect {
        let inset = (12.0 * self.scale).min(panel.w * 0.2);
        let height = 12.0 * self.scale;
        Rect::new(
            panel.x + inset,
            panel.bottom() - inset - height,
            panel.w - 2.0 * inset,
            height,
        )
    }

    pub fn draw(&self, batch: &mut Batch, text: &mut Text, clip: Rect) {
        let Some(clip) = self.bounds.intersection(clip) else {
            return;
        };
        let scale = self.scale;
        let colors = Colors::new(self.data.dark);
        let foreground = rgba(colors.text, 1.0);
        let muted = rgba(colors.muted, 1.0);
        let inset = INSET * scale;
        batch.rounded(self.bounds, 28.0 * scale, rgba(colors.container, 1.0), clip);
        let heading = [self.bounds.x + inset, self.bounds.y + 11.0 * scale];
        let primary = rgba(colors.primary, 1.0);
        arrow(
            batch,
            [heading[0] + 4.0 * scale, heading[1] + 12.0 * scale],
            -scale,
            primary,
            clip,
        );
        arrow(
            batch,
            [heading[0] + 13.0 * scale, heading[1] + 14.0 * scale],
            scale,
            primary,
            clip,
        );
        text.draw(
            batch,
            self.labels.title,
            Rect::new(
                heading[0] + 24.0 * scale,
                heading[1],
                self.bounds.w - inset * 2.0 - 24.0 * scale,
                27.0 * scale,
            ),
            TextStyle::new(18.0 * scale, true),
            foreground,
            clip,
        );

        for i in 0..2 {
            let panel = self.panels[i].offset(self.bounds.x, self.bounds.y);
            let Some(panel_clip) = clip.intersection(panel) else {
                continue;
            };
            let down = i == 0;
            let accent = if down {
                colors.primary
            } else {
                colors.tertiary
            };
            batch.rounded(
                panel,
                14.0 * scale,
                rgba(colors.traffic_tile(down, self.data.dark), 1.0),
                clip,
            );
            let inset = (12.0 * scale).min(panel.w * 0.2);
            let x = panel.x + inset;
            let y = panel.y + 8.0 * scale;
            let width = panel.w - 2.0 * inset;
            let direction = if down { scale } else { -scale };
            arrow(
                batch,
                [x + 6.0 * scale, y + 9.5 * scale],
                direction,
                rgba(accent, 1.0),
                panel_clip,
            );
            let label_width = 18.0 * scale;
            text.draw(
                batch,
                self.labels.directions[i],
                Rect::new(x + label_width, y, width - label_width, 20.0 * scale),
                TextStyle::new(14.0 * scale, true),
                muted,
                panel_clip,
            );
            let rate = &self.labels.rates[i];
            let (number, unit) = rate.split_once(' ').unwrap_or((rate, ""));
            let number_style = TextStyle::new(24.0 * scale, true);
            let number_width = text.measure(number, width, number_style)[0];
            text.draw(
                batch,
                number,
                Rect::new(x, y + 20.0 * scale, width, 31.0 * scale),
                number_style,
                foreground,
                panel_clip,
            );
            let unit_offset = number_width + 4.0 * scale;
            text.draw(
                batch,
                unit,
                Rect::new(
                    x + unit_offset,
                    y + 32.0 * scale,
                    width - unit_offset,
                    18.0 * scale,
                ),
                TextStyle::new(12.0 * scale, false),
                muted,
                panel_clip,
            );
            text.draw(
                batch,
                &self.labels.totals[i],
                Rect::new(x, y + 50.0 * scale, width, 16.0 * scale),
                TextStyle::new(12.0 * scale, false),
                muted,
                panel_clip,
            );
            let plot = self.plot(panel);
            let point = |(index, value): (usize, &Spring)| {
                [
                    plot.x + plot.w * index as f32 / (HISTORY - 1) as f32,
                    plot.bottom() - plot.h * value.value.clamp(0.0, 1.0),
                ]
            };
            if self.curves[i].iter().any(|point| point.value > 0.0003) {
                let mut points = self.curves[i].iter().enumerate().map(point);
                let mut previous = points.next().unwrap_or([0.0, 0.0]);
                for current in points {
                    batch.line(
                        previous,
                        current,
                        1.6 * scale,
                        rgba(accent, 0.6),
                        panel_clip,
                    );
                    previous = current;
                }
            }
        }
        let footer_y = self.bounds.y + self.panels[1].bottom() + GAP * scale;
        let available = self.bounds.w - inset * 2.0;
        let inline = LAYOUT.is_inline(self.bounds.w, scale);
        let columns = if inline { 2.0 } else { 1.0 };
        let width = available / columns;
        for (i, label) in self.labels.routes.iter().enumerate() {
            let x = heading[0] + if inline { i as f32 * width } else { 0.0 };
            let y = footer_y + if inline { 0.0 } else { i as f32 * 18.0 * scale };
            text.draw(
                batch,
                label,
                Rect::new(x, y, width - GAP * scale, 18.0 * scale),
                TextStyle::new(12.0 * scale, false),
                muted,
                clip,
            );
        }
    }
}

fn arrow(batch: &mut Batch, center: [f32; 2], direction: f32, color: [f32; 4], clip: Rect) {
    let scale = direction.abs();
    let tip = [center[0], center[1] + 5.5 * direction];
    batch.line(
        [center[0], center[1] - 5.5 * direction],
        tip,
        1.6 * scale,
        color,
        clip,
    );
    for dx in [-3.8, 3.8] {
        batch.line(
            [center[0] + dx * scale, tip[1] - 4.0 * direction],
            tip,
            1.6 * scale,
            color,
            clip,
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chart_reflows_at_the_shared_width_and_redraws_on_counter_changes() {
        let mut chart = Chart::new();
        let scale = 2.0;
        let width = f32::from(LAYOUT.inline_min_width) * scale;
        let inline = Rect::new(0.0, 0.0, width, f32::from(LAYOUT.inline_height) * scale);
        let stacked = Rect::new(
            0.0,
            0.0,
            width - 1.0,
            f32::from(LAYOUT.stacked_height) * scale,
        );
        chart.update(inline, scale, ChartData::default(), MonotonicInstant::now());
        assert_eq!(chart.panels[0].y, chart.panels[1].y);
        assert!(chart.panels[0].right() < chart.panels[1].x);

        chart.update(
            stacked,
            scale,
            ChartData::default(),
            MonotonicInstant::now(),
        );
        assert_eq!(chart.panels[0].x, chart.panels[1].x);
        assert!(chart.panels[0].bottom() < chart.panels[1].y);
        assert!(chart.panels[1].bottom() < stacked.bottom());

        let data = ChartData {
            totals: [128, 32],
            route_totals: [160, 0],
            ..ChartData::default()
        };
        let (damage, _) = chart.update(stacked, scale, data.clone(), MonotonicInstant::now());
        assert_eq!(damage, Some(stacked));
        assert_eq!(chart.labels.totals, ["Total: 128 B", "Total: 32 B"]);
        assert!(
            chart
                .update(stacked, scale, data, MonotonicInstant::now())
                .0
                .is_none()
        );
    }
}
