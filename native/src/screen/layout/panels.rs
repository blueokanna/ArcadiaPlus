use crate::presentation::{Card, Tone};
use crate::renderer::batch::Rect;
use crate::renderer::text::{Text, TextStyle};

use super::CardLayout;

pub(super) fn build(card: &Card, text: &mut Text, width: f32, scale: f32) -> Option<CardLayout> {
    let mut panel = CardLayout {
        bounds: Rect::default(),
        title: None,
        lines: Vec::new(),
        buttons: Vec::new(),
        tiles: Vec::new(),
    };
    let height = match (card.tone, card.id.as_str()) {
        (Tone::Empty, _) => empty(&mut panel, card, text, width, scale),
        (Tone::Settings, _) => settings(&mut panel, card, text, width, scale),
        (_, "tabs" | "profile-import") => choices(&mut panel, card, width, scale),
        _ => return None,
    };
    panel.bounds = Rect::new(0.0, 0.0, width, height);
    Some(panel)
}

fn empty(panel: &mut CardLayout, card: &Card, text: &mut Text, width: f32, scale: f32) -> f32 {
    let text_width = (width - 24.0 * scale).clamp(1.0, 360.0 * scale);
    let x = (width - text_width) * 0.5;
    let measure = |text: &mut Text, value: &str, size, bold| {
        text.measure(
            value,
            text_width,
            TextStyle {
                lines: 3,
                ..TextStyle::new(size, bold)
            },
        )[1]
    };
    let title_height = measure(text, &card.title, 22.0 * scale, true);
    let title = Rect::new(x, 112.0 * scale, text_width, title_height);
    panel.title = Some(title);
    panel.tiles.push(Rect::new(
        (width - 88.0 * scale) * 0.5,
        0.0,
        88.0 * scale,
        88.0 * scale,
    ));
    let mut y = title.bottom() + 10.0 * scale;
    for value in &card.lines {
        let height = measure(text, value, 14.0 * scale, false);
        panel.lines.push(Rect::new(x, y, text_width, height));
        y += height;
    }
    for button in &card.buttons {
        let [label, _] = text.measure(&button.label, text_width, TextStyle::label(scale));
        let button_width = (label + 56.0 * scale).min(width);
        y += 24.0 * scale;
        panel.buttons.push(Rect::new(
            (width - button_width) * 0.5,
            y,
            button_width,
            48.0 * scale,
        ));
        y += 48.0 * scale;
    }
    y
}

fn settings(panel: &mut CardLayout, card: &Card, text: &mut Text, width: f32, scale: f32) -> f32 {
    let mut y = 0.0;
    if !card.title.is_empty() {
        panel.title = Some(Rect::new(
            44.0 * scale,
            7.0 * scale,
            (width - 56.0 * scale).max(1.0),
            26.0 * scale,
        ));
        y = 36.0 * scale;
    }
    for (button, subtitle) in card.buttons.iter().zip(&card.lines) {
        let label_width = (width - 112.0 * scale).max(1.0);
        let [_, label_height] = text.measure(
            &button.label,
            label_width,
            TextStyle {
                lines: 2,
                ..TextStyle::new(16.0 * scale, false)
            },
        );
        let subtitle_height = if subtitle.is_empty() {
            0.0
        } else {
            text.measure(
                subtitle,
                label_width,
                TextStyle {
                    lines: 2,
                    ..TextStyle::new(13.0 * scale, false)
                },
            )[1]
        };
        let height = (label_height + subtitle_height + 20.0 * scale).max(48.0 * scale);
        panel.buttons.push(Rect::new(0.0, y, width, height));
        panel.tiles.push(Rect::new(
            56.0 * scale,
            y + (height - label_height - subtitle_height) * 0.5,
            label_width,
            label_height,
        ));
        panel.lines.push(Rect::new(
            56.0 * scale,
            y + (height + label_height - subtitle_height) * 0.5,
            label_width,
            subtitle_height,
        ));
        y += height;
    }
    y
}

fn choices(panel: &mut CardLayout, card: &Card, width: f32, scale: f32) -> f32 {
    let gap = 6.0 * scale;
    let columns = if card.id == "tabs" || width >= 308.0 * scale {
        2
    } else {
        1
    };
    let height = if card.id == "tabs" {
        48.0
    } else if columns == 2 {
        64.0
    } else {
        52.0
    } * scale;
    let cell = ((width - gap * (columns - 1) as f32) / columns as f32).max(1.0);
    panel
        .buttons
        .extend(card.buttons.iter().enumerate().map(|(index, _)| {
            Rect::new(
                (index % columns) as f32 * (cell + gap),
                (index / columns) as f32 * (height + gap),
                if columns == 2 && index + 1 == card.buttons.len() && index % columns == 0 {
                    width
                } else {
                    cell
                },
                height,
            )
        }));
    panel.buttons.last().map_or(0.0, |rect| rect.bottom())
}
