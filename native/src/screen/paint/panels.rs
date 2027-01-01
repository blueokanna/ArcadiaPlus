use crate::presentation::{Card, Document, Tone};
use crate::renderer::batch::{Batch, Rect, rgba};
use crate::renderer::text::{Text, TextStyle};
use crate::screen::layout::CardLayout;

use super::{ButtonStyle, Icon, Interaction, center, draw_button, icon, state_layer};

#[allow(clippy::too_many_arguments)]
pub(super) fn draw(
    batch: &mut Batch<'_>,
    text: &mut Text,
    document: &Document,
    card: &Card,
    geometry: &CardLayout,
    scale: f32,
    clip: Rect,
    interaction: &Interaction<'_>,
) -> bool {
    let colors = document.palette;
    let view = interaction.view;
    match (card.tone, card.id.as_str()) {
        (Tone::Empty, _) => {
            let mark = match card.id.as_str() {
                "profiles-empty" => Icon::Profile,
                "requests-stopped" | "proxy-stopped" => Icon::Power,
                "requests-empty" => Icon::Activity,
                _ => Icon::Globe,
            };
            let shape = view.card(geometry.tiles[0]);
            batch.rosette(shape, 0.21, rgba(colors.primary_container, 1.0), clip);
            icon(
                batch,
                mark,
                center(shape),
                34.0 / 24.0 * scale,
                rgba(colors.on_container, 1.0),
                clip,
            );
            let mut draw_label = |label: &str, rect, font_size, bold, color| {
                text.draw(
                    batch,
                    label,
                    view.card(rect),
                    TextStyle {
                        lines: 3,
                        center: true,
                        ..TextStyle::new(font_size * scale, bold)
                    },
                    rgba(color, 1.0),
                    clip,
                );
            };
            if let Some(title) = geometry.title {
                draw_label(&card.title, title, 22.0, true, colors.text);
            }
            for (label, &rect) in card.lines.iter().zip(&geometry.lines) {
                draw_label(label, rect, 14.0, false, colors.muted);
            }
            for (button, &rect) in card.buttons.iter().zip(&geometry.buttons) {
                draw_button(
                    batch,
                    text,
                    button,
                    view.card(rect),
                    clip,
                    scale,
                    interaction,
                    Some(Icon::Profile),
                    colors,
                    ButtonStyle::Filled,
                );
            }
        }
        (Tone::Settings, _) => {
            let mark = match card.id.as_str() {
                "settings-network" => Icon::Globe,
                "settings-service" => Icon::Service,
                "navigation-options"
                | "navigation-placement"
                | "settings-configuration"
                | "tcp-concurrent"
                | "sniffer" => Icon::Adjust,
                _ => Icon::Settings,
            };
            if let Some(label) = geometry.title {
                let rect = view.card(label);
                icon(
                    batch,
                    mark,
                    [rect.x - 20.0 * scale, center(rect)[1]],
                    0.9 * scale,
                    rgba(colors.primary, 1.0),
                    clip,
                );
                text.draw(
                    batch,
                    &card.title,
                    rect,
                    TextStyle::new(16.0 * scale, true),
                    rgba(colors.primary, 1.0),
                    clip,
                );
            }
            let bounds = view.card(geometry.bounds);
            if let Some(first) = geometry.buttons.first() {
                let y = view.card(*first).y;
                batch.rounded(
                    Rect::new(bounds.x, y, bounds.w, bounds.bottom() - y),
                    20.0 * scale,
                    rgba(colors.container, 1.0),
                    clip,
                );
            }
            for (index, (((button, &rect), &title), (&detail, subtitle))) in card
                .buttons
                .iter()
                .zip(&geometry.buttons)
                .zip(&geometry.tiles)
                .zip(geometry.lines.iter().zip(&card.lines))
                .enumerate()
            {
                let rect = view.card(rect);
                if rect.intersection(clip).is_none() {
                    continue;
                }
                let label = view.card(title);
                let ink = rgba(colors.text, if button.enabled { 1.0 } else { 0.55 });
                let leading = match (card.id.as_str(), index) {
                    ("settings-appearance", 1) | ("theme-options", _) => Icon::Adjust,
                    ("settings-service", 0) => Icon::Rules,
                    ("settings-service", 1) => Icon::Profile,
                    _ => mark,
                };
                state_layer(
                    batch,
                    rect,
                    clip,
                    button,
                    colors.primary,
                    interaction,
                    16.0 * scale,
                    scale,
                    colors.primary,
                );
                icon(
                    batch,
                    leading,
                    [rect.x + 27.0 * scale, center(rect)[1]],
                    scale,
                    rgba(colors.primary, 1.0),
                    clip,
                );
                text.draw(
                    batch,
                    &button.label,
                    label,
                    TextStyle {
                        lines: 2,
                        ..TextStyle::new(16.0 * scale, false)
                    },
                    ink,
                    clip,
                );
                if !subtitle.is_empty() {
                    text.draw(
                        batch,
                        subtitle,
                        view.card(detail),
                        TextStyle {
                            lines: 2,
                            ..TextStyle::new(13.0 * scale, false)
                        },
                        rgba(colors.muted, 1.0),
                        clip,
                    );
                }
                let [x, y] = [rect.right() - 26.0 * scale, center(rect)[1]];
                match card.id.as_str() {
                    "navigation-placement" => {
                        let switch = Rect::new(
                            x - 25.0 * scale,
                            y - 13.0 * scale,
                            44.0 * scale,
                            26.0 * scale,
                        );
                        batch.rounded(
                            switch,
                            13.0 * scale,
                            rgba(
                                if button.selected {
                                    colors.primary
                                } else {
                                    colors.outline
                                },
                                1.0,
                            ),
                            clip,
                        );
                        let knob = Rect::new(
                            switch.x + if button.selected { 22.0 } else { 4.0 } * scale,
                            switch.y + 4.0 * scale,
                            18.0 * scale,
                            18.0 * scale,
                        );
                        batch.rounded(
                            knob,
                            9.0 * scale,
                            rgba(
                                if button.selected {
                                    colors.on_primary
                                } else {
                                    colors.container
                                },
                                1.0,
                            ),
                            clip,
                        );
                    }
                    _ if button.selected => icon(
                        batch,
                        Icon::Check,
                        [x, y],
                        0.85 * scale,
                        rgba(colors.primary, 1.0),
                        clip,
                    ),
                    id if id.starts_with("settings-") => {
                        let chevron = [x + 3.0 * scale, y];
                        for side in [-1.0, 1.0] {
                            batch.line(
                                [x - 2.0 * scale, y + side * 5.0 * scale],
                                chevron,
                                1.6 * scale,
                                ink,
                                clip,
                            );
                        }
                    }
                    _ => {}
                }
                if index + 1 < card.buttons.len() {
                    let start = [rect.x + 16.0 * scale, rect.bottom()];
                    let end = [rect.right() - 16.0 * scale, rect.bottom()];
                    batch.line(start, end, scale, rgba(colors.outline, 0.36), clip);
                }
            }
        }
        (_, "tabs" | "profile-import") => {
            let tabs = card.id == "tabs";
            let symbols: &[Icon] = if tabs {
                &[Icon::Activity, Icon::Globe, Icon::Profile]
            } else {
                &[
                    Icon::Link,
                    Icon::Profile,
                    Icon::Copy,
                    Icon::QrCode,
                    Icon::QrScanner,
                ]
            };
            for ((button, &rect), &symbol) in
                card.buttons.iter().zip(&geometry.buttons).zip(symbols)
            {
                draw_button(
                    batch,
                    text,
                    button,
                    view.card(rect),
                    clip,
                    scale,
                    interaction,
                    Some(symbol),
                    colors,
                    ButtonStyle::Segment,
                );
            }
        }
        _ => return false,
    }
    true
}
