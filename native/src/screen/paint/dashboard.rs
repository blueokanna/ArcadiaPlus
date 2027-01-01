use crate::diagnostics::SERVICES;
use crate::presentation::{Action, Card, Document, memory_labels, memory_value};
use crate::renderer::batch::{Batch, Rect, rgba};
use crate::renderer::text::{Text, TextStyle};
use crate::screen::layout::CardLayout;

use super::{
    ButtonStyle, Icon, Interaction, action_icon, center, draw_button, draw_icon_button, icon,
    state_layer,
};

pub(super) struct Panel<'a, 'frame, 'state> {
    pub batch: &'a mut Batch<'frame>,
    pub text: &'a mut Text,
    pub document: &'a Document,
    pub card: &'a Card,
    pub geometry: &'a CardLayout,
    pub scale: f32,
    pub clip: Rect,
    pub interaction: &'a Interaction<'state>,
}

impl Panel<'_, '_, '_> {
    pub fn draw(mut self) -> bool {
        let mark = match self.card.id.as_str() {
            "engine" => {
                self.engine();
                return true;
            }
            "dashboard-sections" => {
                self.dashboard_sections();
                return true;
            }
            "quick" => Icon::Adjust,
            "services" => Icon::Service,
            "exit" => Icon::Globe,
            "speed" => Icon::Speed,
            _ => return false,
        };
        let colors = self.document.palette;
        let scale = self.scale;
        self.rounded(self.geometry.bounds, 28.0, colors.container);
        if let Some(mut rect) = self.geometry.title {
            self.mark(
                mark,
                [rect.x + 10.0 * scale, rect.y + 14.0 * scale],
                0.85,
                colors.primary,
            );
            rect.x += 30.0 * scale;
            rect.w = (rect.w - 82.0 * scale).max(1.0);
            self.label(&self.card.title, rect, 19.0, true, false, colors.text);
        }
        match mark {
            Icon::Adjust => self.quick(),
            Icon::Service => self.services(),
            Icon::Globe => self.exit(),
            Icon::Speed => self.speed(),
            _ => {}
        }
        true
    }

    fn engine(&mut self) {
        let colors = self.document.palette;
        let dark = self.document.dark;
        let scale = self.scale;
        self.rounded(
            self.geometry.bounds,
            28.0,
            if dark { 0x262b33 } else { 0xe8edf2 },
        );
        if let Some(title) = self.geometry.title {
            if title.x - self.geometry.bounds.x > 45.0 * scale {
                let badge = Rect::new(
                    self.geometry.bounds.x + 16.0 * scale,
                    title.y - 3.0 * scale,
                    58.0 * scale,
                    58.0 * scale,
                );
                self.batch.rosette(
                    self.moved(badge),
                    0.14,
                    rgba(colors.primary_container, 1.0),
                    self.clip,
                );
                self.mark(Icon::Shield, center(badge), 1.15, colors.primary);
            }
            self.label(&self.card.title, title, 22.0, true, false, colors.text);
        }
        let status = self.geometry.lines[0];
        self.rounded(status, 12.0, colors.high);
        self.mark(
            Icon::Power,
            [status.x + 12.0 * scale, center(status)[1]],
            0.55,
            colors.muted,
        );
        self.label(
            &self.card.lines[0],
            Rect::new(
                status.x + 19.0 * scale,
                status.y + 3.0 * scale,
                (status.w - 24.0 * scale).max(1.0),
                status.h,
            ),
            12.0,
            false,
            true,
            colors.text,
        );
        self.label(
            &self.card.lines[1],
            self.geometry.lines[1],
            14.0,
            false,
            false,
            colors.muted,
        );
        self.button(
            0,
            Some(action_icon(&self.card.buttons[0]).unwrap_or(Icon::Add)),
            ButtonStyle::Filled,
        );

        let memory = self.geometry.tiles[0];
        self.rounded(memory, 16.0, colors.container);
        let pad = 12.0 * scale;
        let width = ((memory.w - 3.0 * pad) * 0.5).max(1.0);
        for (i, (label, bytes)) in memory_labels(self.document.language)
            .into_iter()
            .zip(self.document.memory)
            .enumerate()
        {
            let accent = if i == 0 {
                colors.primary
            } else {
                colors.tertiary
            };
            let x = memory.x + pad + i as f32 * (width + pad);
            let y = memory.y + 8.0 * scale;
            self.mark(
                if i == 0 { Icon::Service } else { Icon::Adjust },
                [x + 7.0 * scale, y + 11.0 * scale],
                0.58,
                accent,
            );
            self.label(
                label,
                Rect::new(
                    x + 19.0 * scale,
                    y,
                    (width - 19.0 * scale).max(1.0),
                    22.0 * scale,
                ),
                14.0,
                true,
                false,
                colors.text,
            );
            self.label(
                &memory_value(bytes),
                Rect::new(x, y + 24.0 * scale, width, 25.0 * scale),
                17.0,
                true,
                false,
                colors.text,
            );
            let track = Rect::new(x, memory.bottom() - 15.0 * scale, width, 7.0 * scale);
            self.rounded(track, 4.0, colors.traffic_tile(i == 0, dark));
            if let Some(bytes) = bytes {
                let fraction = (bytes as f32 / 300_000_000.0).clamp(0.0, 1.0);
                self.rounded(
                    Rect::new(track.x, track.y, track.w * fraction, track.h),
                    4.0,
                    accent,
                );
            }
        }
    }

    fn quick(&mut self) {
        let colors = self.document.palette;
        let scale = self.scale;
        let modes = self.card.routing_mode_count();
        for (index, mark) in [Icon::Rules, Icon::Globe, Icon::Direct]
            .into_iter()
            .take(modes)
            .enumerate()
        {
            self.button(index, Some(mark), ButtonStyle::Segment);
        }
        self.button(modes, Some(Icon::Rules), ButtonStyle::Text);
        #[cfg(target_os = "android")]
        self.button(
            modes + 1,
            Some(Icon::Shield),
            if self.card.buttons[modes + 1].selected {
                ButtonStyle::Tonal
            } else {
                ButtonStyle::Outlined
            },
        );
        #[cfg(not(target_os = "android"))]
        for (button, &rect) in self
            .card
            .buttons
            .iter()
            .zip(&self.geometry.buttons)
            .skip(modes + 1)
        {
            #[cfg(feature = "desktop")]
            let mark = if button.has_action_kind(Action::Tunnel(false)) {
                Icon::Tunnel
            } else {
                Icon::Globe
            };
            #[cfg(not(feature = "desktop"))]
            let mark = Icon::Globe;
            self.toggle(button, rect, mark);
        }
        if let (Some(label), Some(&rect)) = (self.card.lines.first(), self.geometry.lines.first()) {
            if rect.h > 36.0 * scale {
                self.rounded(rect, 16.0, colors.high);
            }
            self.label(
                label,
                rect.offset(0.0, (rect.h - 20.0 * scale) * 0.5),
                12.0,
                true,
                true,
                colors.muted,
            );
        }
    }

    fn dashboard_sections(&mut self) {
        let colors = self.document.palette;
        let scale = self.scale;
        let marks = [
            Icon::Shield,
            Icon::Adjust,
            Icon::Service,
            Icon::Activity,
            Icon::Globe,
            Icon::Speed,
        ];
        let rows = self
            .card
            .buttons
            .iter()
            .zip(&self.geometry.buttons)
            .zip(marks);
        for (index, ((button, &rect), mark)) in rows.enumerate() {
            if index == 0 {
                self.mark(
                    mark,
                    [rect.x + 23.0 * scale, center(rect)[1]],
                    0.82,
                    colors.primary,
                );
                self.label(
                    &button.label,
                    Rect::new(
                        rect.x + 38.0 * scale,
                        rect.y + 14.0 * scale,
                        (rect.w - 86.0 * scale).max(1.0),
                        24.0 * scale,
                    ),
                    14.0,
                    true,
                    false,
                    colors.text,
                );
                self.mark(
                    Icon::Lock,
                    [rect.right() - 28.0 * scale, center(rect)[1]],
                    0.82,
                    colors.muted,
                );
            } else {
                self.toggle(button, rect, mark);
            }
        }
    }

    fn toggle(&mut self, button: &crate::presentation::Button, rect: Rect, mark: Icon) {
        let colors = self.document.palette;
        let scale = self.scale;
        self.rounded(rect, 16.0, colors.high);
        state_layer(
            self.batch,
            self.moved(rect),
            self.clip,
            button,
            colors.text,
            self.interaction,
            16.0 * scale,
            scale,
            colors.primary,
        );
        let label = Rect::new(rect.x, rect.y, (rect.w - 56.0 * scale).max(1.0), rect.h);
        let quiet = Interaction::default();
        draw_button(
            self.batch,
            self.text,
            button,
            self.moved(label),
            self.clip,
            scale,
            &quiet,
            Some(mark),
            colors,
            ButtonStyle::Leading(colors.text),
        );
        let toggle = Rect::new(
            rect.right() - 53.0 * scale,
            rect.y + (rect.h - 30.0 * scale) * 0.5,
            44.0 * scale,
            30.0 * scale,
        );
        let alpha = if button.enabled { 1.0 } else { 0.38 };
        if button.selected {
            self.batch.rounded(
                self.moved(toggle),
                15.0 * scale,
                rgba(colors.primary, alpha),
                self.clip,
            );
        } else {
            self.batch.outline(
                self.moved(toggle),
                15.0 * scale,
                2.0 * scale,
                rgba(colors.muted, alpha),
                self.clip,
            );
        }
        let knob_size = if button.selected { 22.0 } else { 16.0 } * scale;
        let knob_center = toggle.x + if button.selected { 29.0 } else { 14.0 } * scale;
        let knob = Rect::new(
            knob_center - knob_size * 0.5,
            center(toggle)[1] - knob_size * 0.5,
            knob_size,
            knob_size,
        );
        let ink = if button.selected {
            colors.on_primary
        } else {
            colors.muted
        };
        self.batch.rounded(
            self.moved(knob),
            knob_size * 0.5,
            rgba(ink, alpha),
            self.clip,
        );
        if button.selected {
            self.mark(Icon::Check, center(knob), 0.54, colors.primary);
        }
    }

    fn services(&mut self) {
        let colors = self.document.palette;
        let scale = self.scale;
        let active = self.card.buttons[0].has_action_kind(Action::CancelDiagnostic);
        self.icon_button(
            0,
            if active { Icon::Close } else { Icon::Download },
            ButtonStyle::Tonal,
        );
        let route = &self.card.lines[0];
        let row = self.geometry.lines[0];
        let width = self
            .text
            .measure(route, row.w, TextStyle::new(12.0 * scale, false))[0]
            + 34.0 * scale;
        let chip = Rect::new(row.x, row.y, width.min(row.w), row.h);
        self.rounded(chip, 14.0, colors.high);
        self.mark(
            Icon::Globe,
            [chip.x + 13.0 * scale, chip.y + chip.h * 0.5],
            0.57,
            colors.muted,
        );
        self.label(
            route,
            Rect::new(
                chip.x + 24.0 * scale,
                chip.y + 5.0 * scale,
                (chip.w - 26.0 * scale).max(1.0),
                chip.h,
            ),
            12.0,
            false,
            false,
            colors.text,
        );
        for (index, (service, &tile)) in SERVICES.iter().zip(&self.geometry.tiles).enumerate() {
            self.rounded(tile, 16.0, colors.high);
            let stamp = if index == 0 { 28.0 } else { 24.0 } * scale;
            let img = Rect::new(
                tile.x + (tile.w - stamp) * 0.5,
                tile.y + 7.0 * scale,
                stamp,
                stamp,
            );
            let tint = service
                .tint
                .map(|color| color[usize::from(self.document.dark)]);
            self.batch
                .symbol(self.moved(img), service.symbol, tint, self.clip);
            let label = &self.card.lines[index + 1];
            let value = label
                .split_once(" · ")
                .map_or(label.as_str(), |(_, value)| value);
            self.label(
                value,
                Rect::new(tile.x, tile.y + 36.0 * scale, tile.w, 21.0 * scale),
                12.0,
                true,
                true,
                colors.text,
            );
        }
    }

    fn exit(&mut self) {
        let colors = self.document.palette;
        let scale = self.scale;
        let mark = action_icon(&self.card.buttons[0]).unwrap_or(Icon::Refresh);
        self.icon_button(0, mark, ButtonStyle::Outlined);
        self.wrap_label(
            &self.card.lines[0],
            self.geometry.lines[0],
            16.0,
            3,
            true,
            colors.text,
        );
        self.wrap_label(
            &self.card.lines[1],
            self.geometry.lines[1],
            12.0,
            2,
            false,
            colors.muted,
        );
        crate::renderer::globe::draw(
            self.batch,
            self.moved(self.geometry.tiles[0]),
            scale,
            colors,
            self.document.exit_coordinates,
            self.clip,
        );
        for index in 0..2 {
            let row = self.geometry.lines[index + 2];
            let (family, address) = self.card.lines[index + 2]
                .split_once(" · ")
                .unwrap_or(("", "—"));
            let copy = self
                .geometry
                .buttons
                .iter()
                .skip(1)
                .position(|button| row.contains(center(*button)));
            self.rounded(row, 16.0, colors.high);
            let chip = Rect::new(
                row.x + 8.0 * scale,
                center(row)[1] - 12.0 * scale,
                42.0 * scale,
                24.0 * scale,
            );
            self.rounded(
                chip,
                12.0,
                colors.traffic_tile(index == 0, self.document.dark),
            );
            self.label(
                family,
                chip.offset(0.0, 3.0 * scale),
                12.0,
                true,
                true,
                if index == 0 {
                    colors.primary
                } else {
                    colors.tertiary
                },
            );
            let inset = 58.0 * scale;
            let trailing = if copy.is_some() { 48.0 } else { 8.0 } * scale;
            let bounds = Rect::new(
                row.x + inset,
                row.y,
                (row.w - inset - trailing).max(1.0),
                row.h,
            );
            let style = TextStyle {
                lines: 3,
                ..TextStyle::new(14.0 * scale, true)
            };
            let height = self.text.measure(address, bounds.w, style)[1];
            self.wrap_label(
                address,
                bounds.offset(0.0, ((row.h - height) * 0.5).max(0.0)),
                14.0,
                3,
                true,
                colors.text,
            );
            if let Some(button) = copy {
                self.icon_button(button + 1, Icon::Copy, ButtonStyle::Text);
            }
        }
        for (line, &rect) in self.card.lines.iter().zip(&self.geometry.lines).skip(4) {
            let (title, value) = line.split_once(" · ").unwrap_or(("", line.as_str()));
            self.rounded(rect, 16.0, colors.high);
            let content = rect.padded(-9.0 * scale);
            self.label(title, content, 12.0, false, false, colors.muted);
            self.wrap_label(
                value,
                content.offset(0.0, 17.0 * scale),
                13.0,
                2,
                true,
                colors.text,
            );
        }
    }

    fn speed(&mut self) {
        let colors = self.document.palette;
        let scale = self.scale;
        let marks = [Icon::Globe, Icon::Direct];
        for (index, mark) in marks.into_iter().enumerate() {
            self.button(
                index,
                action_icon(&self.card.buttons[index]).or(Some(mark)),
                ButtonStyle::Filled,
            );
        }
        let lang = self.document.language;
        let directions = [lang.get("Download", "下载"), lang.get("Upload", "上传")];
        for (i, &tile) in self.geometry.tiles.iter().enumerate() {
            self.rounded(tile, 16.0, colors.traffic_tile(i == 0, self.document.dark));
            let inset = tile.padded(-12.0 * scale);
            self.label(directions[i], inset, 14.0, true, false, colors.text);
            self.label(
                &self.card.lines[i],
                inset.offset(0.0, 25.0 * scale),
                18.0,
                true,
                false,
                colors.text,
            );
        }
        for (line, &rect) in self.card.lines.iter().skip(2).zip(&self.geometry.lines) {
            self.label(line, rect, 12.0, false, false, colors.muted);
        }
    }

    fn moved(&self, rect: Rect) -> Rect {
        self.interaction.view.card(rect)
    }

    fn rounded(&mut self, rect: Rect, radius: f32, fill: u32) {
        self.batch.rounded(
            self.moved(rect),
            radius * self.scale,
            rgba(fill, 1.0),
            self.clip,
        );
    }

    fn mark(&mut self, mark: Icon, [x, y]: [f32; 2], size: f32, color: u32) {
        icon(
            self.batch,
            mark,
            [
                x + self.interaction.view.x,
                y - self.interaction.view.scroll,
            ],
            size * self.scale,
            rgba(color, 1.0),
            self.clip,
        );
    }

    fn label(&mut self, value: &str, rect: Rect, size: f32, bold: bool, center: bool, color: u32) {
        self.text.draw(
            self.batch,
            value,
            self.moved(rect),
            TextStyle {
                center,
                ..TextStyle::new(size * self.scale, bold)
            },
            rgba(color, 1.0),
            self.clip,
        );
    }

    fn wrap_label(
        &mut self,
        value: &str,
        rect: Rect,
        size: f32,
        lines: u8,
        bold: bool,
        color: u32,
    ) {
        self.text.draw(
            self.batch,
            value,
            self.moved(rect),
            TextStyle {
                lines,
                ..TextStyle::new(size * self.scale, bold)
            },
            rgba(color, 1.0),
            self.clip,
        );
    }

    fn button(&mut self, index: usize, mark: Option<Icon>, style: ButtonStyle) {
        let button = &self.card.buttons[index];
        let rect = self.moved(self.geometry.buttons[index]);
        draw_button(
            self.batch,
            self.text,
            button,
            rect,
            self.clip,
            self.scale,
            self.interaction,
            mark,
            self.document.palette,
            style,
        );
    }

    fn icon_button(&mut self, index: usize, mark: Icon, style: ButtonStyle) {
        let button = &self.card.buttons[index];
        let rect = self.moved(self.geometry.buttons[index]);
        draw_icon_button(
            self.batch,
            button,
            rect,
            self.clip,
            self.scale,
            self.interaction,
            mark,
            self.document.palette,
            style,
        );
    }
}
