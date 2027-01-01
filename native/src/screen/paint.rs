use crate::model::Page;
use crate::presentation::{Button, Document, Tone};
use crate::renderer::batch::{Batch, Rect, rgba};
use crate::renderer::chart::Chart;
use crate::renderer::text::{Text, TextStyle};

use super::Layout;

#[derive(Default)]
pub(crate) struct Interaction<'a> {
    pub hover: Option<&'a str>,
    pub pressed: Option<&'a str>,
    pub focus: Option<&'a str>,
    pub scroll: f32,
    pub selection: f32,
}

pub(crate) fn paint(
    batch: &mut Batch,
    text: &mut Text,
    chart: &Chart,
    document: &Document,
    layout: &Layout,
    interaction: &Interaction<'_>,
) {
    let screen = layout.area;
    let scale = layout.scale;
    let colors = document.palette;
    let dark = document.dark;
    let wide = layout.rail.is_some();
    let tint = if dark { 0x7eabd8 } else { 0x789abc };
    let ornament = (screen.w * 0.42).clamp(186.0 * scale, 438.0 * scale);
    batch.rosette(
        Rect::new(screen.right() - ornament * 1.12, screen.y + screen.h * 0.07, ornament, ornament),
        0.44,
        rgba(tint, if dark { 0.08 } else { 0.18 }),
        screen,
    );
    batch.rosette(
        Rect::new(screen.x - ornament * 0.61, screen.y + screen.h * 0.64, ornament, ornament),
        0.14,
        rgba(colors.tertiary, if dark { 0.10 } else { 0.09 }),
        screen,
    );

    let heading = layout.heading_text(document);
    text.draw(batch, heading, layout.heading, TextStyle::new(31.0 * scale, true), rgba(colors.text, 1.0), screen);
    for (button, rect) in layout.heading_actions(document) {
        let glyph = if document.back.as_ref() == Some(button) { Icon::Back } else { Icon::Refresh };
        draw_button(batch, text, button, rect, screen, colors.high, colors.text, scale, interaction, Some(glyph), true);
    }

    if let Some(brand) = layout.brand {
        let plate = Rect::new(brand.x, brand.y, 40.0 * scale, 40.0 * scale);
        batch.rounded(plate, 13.0 * scale, rgba(colors.container, 1.0), screen);
        icon(batch, Icon::Brand, center(plate), scale, rgba(colors.text, 1.0), screen);
        let label = Rect::new(plate.right() + 10.0 * scale, plate.y + 9.0 * scale,
            (brand.right() - plate.right() - 10.0 * scale).max(1.0), 24.0 * scale);
        text.draw(batch, "ArcadiaPro", label, TextStyle::new(17.0 * scale, true), rgba(colors.text, 1.0), screen);
    }

    for (card, geometry) in document.cards.iter().zip(&layout.cards) {
        let offset = -interaction.scroll;
        let bounds = geometry.bounds.offset(0.0, offset);
        let clip = layout.content;
        if bounds.intersection(clip).is_none() { continue; }
        if card.tone == Tone::Chart {
            chart.draw(batch, text, clip);
            continue;
        }
        let primary = card.tone == Tone::Primary;
        let card_fill = if primary { colors.primary_container } else { colors.container };
        batch.rounded(bounds, 28.0 * scale, rgba(card_fill, 0.98), clip);
        if let Some(rect) = geometry.title {
            let rect = rect.offset(0.0, offset);
            let mark = match card.id.as_str() {
                "engine" if wide => Some(Icon::Shield),
                "quick" => Some(Icon::Adjust),
                "services" => Some(Icon::Service),
                "speed" => Some(Icon::Speed),
                _ => None,
            };
            let mut label = rect;
            if let Some(mark) = mark {
                icon(batch, mark, [rect.x + 10.0 * scale, rect.y + 12.0 * scale], scale * 0.86,
                    rgba(colors.primary, 1.0), clip);
                label.x += 28.0 * scale;
                label.w = (label.w - 28.0 * scale).max(1.0);
            }
            let style = TextStyle { lines: 3, ..TextStyle::new(if primary { 22.0 } else { 19.0 } * scale, true) };
            text.draw(batch, &card.title, label, style, rgba(colors.text, 1.0), clip);
        }
        for (index, (value, rect)) in card.lines.iter().zip(&geometry.lines).enumerate() {
            let rect = rect.offset(0.0, offset);
            if primary && index == 0 {
                let style = TextStyle::new(12.0 * scale, false);
                let width = (text.measure(value, rect.w, style)[0] + 26.0 * scale).min(rect.w);
                let pill = Rect::new(rect.x, rect.y, width, 22.0 * scale);
                batch.rounded(pill, 11.0 * scale, rgba(colors.high, 1.0), clip);
                text.draw(batch, value, pill.padded(-4.0 * scale), TextStyle { center: true, ..style }, rgba(colors.text, 1.0), clip);
            } else {
                let style = TextStyle { lines: 6, ..TextStyle::new(14.0 * scale, false) };
                text.draw(batch, value, rect, style,
                    rgba(if card.tone == Tone::Error { colors.error } else { colors.muted }, 1.0), clip);
            }
        }
        for (index, (button, rect)) in card.buttons.iter().zip(&geometry.buttons).enumerate() {
            let rect = rect.offset(0.0, offset);
            let fill = if button.selected && primary { colors.primary }
                else if button.selected { colors.primary_container } else { colors.high };
            let foreground = if button.selected && primary { colors.on_primary } else { colors.text };
            let symbol = match (card.id.as_str(), index) {
                ("quick", 0 | 3) => Some(Icon::Rules),
                ("quick", 1) => Some(Icon::Globe),
                ("quick", 2) => Some(Icon::Direct),
                ("file", _) => Some(Icon::Add),
                _ => None,
            };
            draw_button(batch, text, button, rect, clip, fill, foreground, scale, interaction, symbol, true);
        }
    }

    if let Some(shell) = layout.rail.or(layout.bar) {
        let radius = if wide { 26.0 } else { 34.0 } * scale;
        batch.rounded(shell.padded(1.0 * scale), radius + scale, rgba(colors.outline, if dark { 0.52 } else { 0.32 }), screen);
        batch.rounded_gradient(shell, radius, rgba(colors.container, 0.98), rgba(colors.high, 1.0), 13.0 * scale, screen);
    }
    if let Some(first) = layout.navigation.first() {
        let step = layout.navigation.get(1).map_or([0.0, 0.0], |second| [second.x - first.x, second.y - first.y]);
        let slot = first.offset(step[0] * interaction.selection, step[1] * interaction.selection);
        let pill = if wide { slot } else {
            let width = (slot.w - 4.0 * scale).max(1.0).min(70.0 * scale);
            Rect::new(slot.x + (slot.w - width) * 0.5, slot.y + 1.0 * scale, width, slot.h - 2.0 * scale)
        };
        let selected = if dark && !wide { colors.surface } else { colors.primary_container };
        batch.rounded_gradient(pill, if wide { 16.0 } else { 33.0 } * scale,
            rgba(selected, 1.0), rgba(colors.container, 1.0), if wide { 8.0 * scale } else { 0.0 }, screen);
    }
    for ((button, rect), page) in document.nav.iter().zip(&layout.navigation).zip(Page::ALL) {
        let ink = if button.selected {
            if dark && !wide { colors.tertiary } else { colors.primary }
        } else { colors.text };
        let symbol = Icon::from(page);
        if wide {
            draw_button(batch, text, button, *rect, screen, colors.high, ink, scale, interaction, Some(symbol), false);
        } else {
            state_layer(batch, *rect, screen, button, ink, interaction, 28.0 * scale);
            icon(batch, symbol, [rect.x + rect.w * 0.5, rect.y + 19.0 * scale], scale * 1.05, rgba(ink, 1.0), screen);
            text.draw(batch, &button.label, Rect::new(rect.x, rect.y + 36.0 * scale, rect.w, 23.0 * scale),
                TextStyle { center: true, ..TextStyle::new(12.0 * scale, true) }, rgba(ink, 1.0), screen);
        }
    }
}

fn state_layer(batch: &mut Batch, rect: Rect, clip: Rect, button: &Button, ink: u32, interaction: &Interaction<'_>, radius: f32) {
    let token = Some(button.token.as_str());
    if token == interaction.focus {
        batch.rounded(rect.padded(1.0), radius + 1.0, rgba(ink, 0.26), clip);
    }
    if token == interaction.pressed || token == interaction.hover {
        batch.rounded(rect, radius, rgba(ink, if token == interaction.pressed { 0.15 } else { 0.07 }), clip);
    }
}

#[allow(clippy::too_many_arguments)]
fn draw_button(batch: &mut Batch, text: &mut Text, button: &Button, rect: Rect, clip: Rect,
    fill: u32, ink: u32, scale: f32, interaction: &Interaction<'_>, symbol: Option<Icon>, fill_button: bool) {
    if rect.intersection(clip).is_none() { return; }
    let radius = if Some(button.token.as_str()) == interaction.pressed { 13.0 } else { 22.0 } * scale;
    if fill_button { batch.rounded(rect, radius, rgba(fill, if button.enabled { 1.0 } else { 0.56 }), clip); }
    state_layer(batch, rect, clip, button, ink, interaction, radius);
    let color = rgba(ink, if button.enabled { 1.0 } else { 0.54 });
    let mut label = Rect::new(rect.x + 4.0 * scale, rect.y + (rect.h - 19.0 * scale) * 0.5,
        (rect.w - 8.0 * scale).max(1.0), 22.0 * scale);
    let mut style = TextStyle { center: true, ..TextStyle::new(14.0 * scale, true) };
    if let Some(symbol) = symbol {
        let icon_x = if fill_button { rect.x + 16.0 * scale } else { rect.x + 23.0 * scale };
        icon(batch, symbol, [icon_x, center(rect)[1]], scale * 0.82, color, clip);
        label.x = icon_x + 15.0 * scale;
        label.w = (rect.right() - label.x - 4.0 * scale).max(1.0);
        style.center = fill_button;
        if matches!(symbol, Icon::Back | Icon::Refresh) && rect.w <= 54.0 * scale { return; }
    }
    text.draw(batch, &button.label, label, style, color, clip);
}

fn center(rect: Rect) -> [f32; 2] { [rect.x + rect.w * 0.5, rect.y + rect.h * 0.5] }

#[derive(Clone, Copy)]
enum Icon { Brand, Home, Globe, Profile, Activity, Adjust, Shield, Add, Direct, Rules, Back, Refresh, Service, Speed }

impl From<Page> for Icon {
    fn from(page: Page) -> Self {
        match page {
            Page::Overview => Self::Home,
            Page::Proxies => Self::Globe,
            Page::Profiles => Self::Profile,
            Page::Activity | Page::Logs | Page::Rules => Self::Activity,
            Page::Settings => Self::Adjust,
        }
    }
}

fn icon(batch: &mut Batch, mark: Icon, [cx, cy]: [f32; 2], scale: f32, color: [f32; 4], clip: Rect) {
    let strokes: &[&[[f32; 2]]] = match mark {
        Icon::Brand => &[&[[2., 20.], [12., 3.], [22., 20.]], &[[7., 20.], [17., 20.]]],
        Icon::Home => &[&[[3., 11.], [12., 3.], [21., 11.], [19., 11.], [19., 21.], [14., 21.], [14., 14.], [10., 14.], [10., 21.], [5., 21.], [5., 11.], [3., 11.]]],
        Icon::Globe => &[
            &[[12., 2.], [19., 5.], [22., 12.], [19., 19.], [12., 22.], [5., 19.], [2., 12.], [5., 5.], [12., 2.]],
            &[[2., 12.], [22., 12.]], &[[12., 2.], [8., 7.], [7., 12.], [8., 17.], [12., 22.], [16., 17.], [17., 12.], [16., 7.], [12., 2.]],
        ],
        Icon::Profile => &[&[[5., 3.], [14., 3.], [19., 8.], [19., 21.], [5., 21.], [5., 3.]], &[[14., 3.], [14., 8.], [19., 8.]], &[[8., 12.], [16., 12.]], &[[8., 16.], [16., 16.]]],
        Icon::Activity => &[&[[4., 9.], [8., 5.], [12., 9.]], &[[8., 5.], [8., 19.]], &[[12., 15.], [16., 19.], [20., 15.]], &[[16., 19.], [16., 5.]]],
        Icon::Adjust => &[&[[3., 8.], [21., 8.]], &[[3., 16.], [21., 16.]], &[[8., 5.], [8., 11.]], &[[16., 13.], [16., 19.]]],
        Icon::Shield => &[&[[12., 2.], [21., 6.], [20., 14.], [17., 19.], [12., 22.], [7., 19.], [4., 14.], [3., 6.], [12., 2.]]],
        Icon::Add => &[&[[12., 5.], [12., 19.]], &[[5., 12.], [19., 12.]]],
        Icon::Direct => &[&[[3., 12.], [21., 12.]], &[[15., 6.], [21., 12.], [15., 18.]]],
        Icon::Rules => &[&[[3., 7.], [11., 7.]], &[[3., 15.], [11., 15.]], &[[14., 14.], [17., 17.], [22., 10.]]],
        Icon::Back => &[&[[13., 5.], [6., 12.], [13., 19.]], &[[6., 12.], [21., 12.]]],
        Icon::Refresh => &[&[[20., 9.], [17., 5.], [11., 3.], [5., 6.], [3., 12.], [6., 18.], [12., 21.], [18., 18.]], &[[21., 4.], [21., 10.], [15., 10.]]],
        Icon::Service => &[&[[2., 12.], [7., 12.], [10., 5.], [14., 19.], [17., 12.], [22., 12.]]],
        Icon::Speed => &[&[[3., 18.], [3., 11.], [7., 5.], [12., 3.], [17., 5.], [21., 11.], [21., 18.], [3., 18.]], &[[12., 14.], [17., 8.]]],
    };
    let point = |[x, y]: [f32; 2]| [cx + (x - 12.0) * scale, cy + (y - 12.0) * scale];
    for path in strokes {
        for segment in path.windows(2) {
            batch.line(point(segment[0]), point(segment[1]), 1.75 * scale, color, clip);
        }
    }
}
