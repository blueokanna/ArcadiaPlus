use crate::appearance::{Colors, NavigationMaterial};
use crate::model::Page;
use crate::presentation::{Action, Button, Document, Tone};
use crate::renderer::batch::{Batch, Rect, rgba};
use crate::renderer::chart::Chart;
use crate::renderer::text::{Text, TextStyle};

use super::{Layout, ViewPosition};

mod dashboard;
mod icons;
mod panels;

use icons::{Icon, icon};

#[derive(Default)]
pub(crate) struct Interaction<'a> {
    pub hover: Option<&'a str>,
    pub pressed: Option<&'a str>,
    pub focus: Option<&'a str>,
    pub view: ViewPosition,
    pub backdrop_scroll: f32,
    pub selection: f32,
    pub navigation_preview: Option<usize>,
}

pub(crate) fn paint(
    batch: &mut Batch,
    text: &mut Text,
    chart: &Chart,
    document: &Document,
    layout: &Layout,
    interaction: &Interaction<'_>,
    damage: Rect,
) {
    paint_scene(batch, text, chart, document, layout, interaction, damage);
    if batch.recycle_atlas() {
        paint_scene(batch, text, chart, document, layout, interaction, damage);
    }
}

fn paint_scene(
    batch: &mut Batch,
    text: &mut Text,
    chart: &Chart,
    document: &Document,
    layout: &Layout,
    interaction: &Interaction<'_>,
    damage: Rect,
) {
    if let Some((backdrop, geometry, scroll)) =
        layout.underlay(document, interaction.backdrop_scroll)
    {
        paint_frame(
            batch,
            text,
            chart,
            backdrop,
            geometry,
            &Interaction {
                view: ViewPosition { x: 0.0, scroll },
                selection: backdrop.selected_destination() as f32,
                ..Interaction::default()
            },
            damage,
        );
        batch.rounded(layout.area, 0.0, rgba(0x000000, 0.38), damage);
    }
    paint_frame(batch, text, chart, document, layout, interaction, damage);
}

fn paint_frame(
    batch: &mut Batch,
    text: &mut Text,
    chart: &Chart,
    document: &Document,
    layout: &Layout,
    interaction: &Interaction<'_>,
    damage: Rect,
) {
    let screen = layout.sheet.unwrap_or(layout.area);
    let Some(clip) = screen.intersection(damage) else {
        return;
    };
    let page_clip = clip.intersection(layout.page_area).unwrap_or_default();
    let view = interaction.view;
    let scale = layout.scale;
    let colors = document.palette;
    let dark = document.dark;
    let wide = layout.rail.is_some();
    if let Some(sheet) = layout.sheet {
        batch.rounded(sheet, 28.0 * scale, rgba(colors.container, 1.0), damage);
        batch.rounded(
            Rect::new(
                sheet.x + (sheet.w - 32.0 * scale) * 0.5,
                sheet.y + 12.0 * scale,
                32.0 * scale,
                4.0 * scale,
            ),
            2.0 * scale,
            rgba(colors.outline, 1.0),
            clip,
        );
    } else {
        let tint = if dark { 0x7eabd8 } else { 0x789abc };
        let ornament = (screen.w * 0.42).clamp(186.0 * scale, 438.0 * scale);
        batch.rosette(
            Rect::new(
                screen.right() - ornament * 1.12,
                screen.y + screen.h * 0.07,
                ornament,
                ornament,
            ),
            0.44,
            rgba(tint, if dark { 0.027 } else { 0.18 }),
            clip,
        );
        batch.rosette(
            Rect::new(
                screen.x - ornament * 0.61,
                screen.y + screen.h * 0.64,
                ornament,
                ornament,
            ),
            0.14,
            rgba(colors.tertiary, if dark { 0.024 } else { 0.09 }),
            clip,
        );
    }

    let heading = layout.heading_text(document);
    text.draw(
        batch,
        heading,
        view.chrome(layout.heading),
        TextStyle::new(
            match document.page {
                Page::Overview => 30.0,
                Page::Activity | Page::Settings | Page::Proxies => 28.0,
                _ => 22.0,
            } * scale,
            true,
        ),
        rgba(colors.text, 1.0),
        page_clip,
    );
    for (button, rect) in layout.heading_actions(document) {
        let rect = view.chrome(rect);
        if rect.intersection(page_clip).is_none() {
            continue;
        }
        let glyph = if document.back.as_ref() == Some(button) {
            Icon::Back
        } else if document.configure.as_ref() == Some(button) {
            Icon::Layout
        } else if document.page == Page::Profiles {
            Icon::Add
        } else {
            Icon::Refresh
        };
        draw_icon_button(
            batch,
            button,
            rect,
            page_clip,
            scale,
            interaction,
            glyph,
            colors,
            match glyph {
                Icon::Layout | Icon::Add => ButtonStyle::Tonal,
                Icon::Refresh => ButtonStyle::Outlined,
                _ => ButtonStyle::Text,
            },
        );
    }

    if let Some(brand) = layout.brand {
        let plate = Rect::new(brand.x, brand.y, 40.0 * scale, 40.0 * scale);
        batch.rounded(plate, 13.0 * scale, rgba(colors.container, 1.0), clip);
        icon(
            batch,
            Icon::Brand,
            center(plate),
            scale,
            rgba(colors.text, 1.0),
            clip,
        );
        if !layout.compact_rail {
            let label = Rect::new(
                plate.right() + 10.0 * scale,
                plate.y + 9.0 * scale,
                (brand.right() - plate.right() - 10.0 * scale).max(1.0),
                24.0 * scale,
            );
            text.draw(
                batch,
                "ArcadiaPro",
                label,
                TextStyle::new(17.0 * scale, true),
                rgba(colors.text, 1.0),
                clip,
            );
        }
    }

    let content_clip = layout.content.intersection(clip).unwrap_or_default();
    for (card, geometry) in document.cards.iter().zip(&layout.cards) {
        let bounds = view.card(geometry.bounds);
        let clip = content_clip;
        if bounds.padded(1.0).intersection(clip).is_none() {
            continue;
        }
        if card.tone == Tone::Chart {
            chart.draw(batch, text, clip);
            continue;
        }
        if panels::draw(
            batch,
            text,
            document,
            card,
            geometry,
            scale,
            clip,
            interaction,
        ) {
            continue;
        }
        if (dashboard::Panel {
            batch,
            text,
            document,
            card,
            geometry,
            scale,
            clip,
            interaction,
        })
        .draw()
        {
            continue;
        }
        let primary = card.tone == Tone::Primary;
        let card_fill = if primary {
            colors.primary_container
        } else {
            colors.container
        };
        batch.rounded(bounds, 28.0 * scale, rgba(card_fill, 0.98), clip);
        if let Some(rect) = geometry.title {
            let rect = view.card(rect);
            let style = TextStyle {
                lines: 3,
                ..TextStyle::new(if primary { 22.0 } else { 19.0 } * scale, true)
            };
            text.draw(
                batch,
                &card.title,
                rect,
                style,
                rgba(colors.text, 1.0),
                clip,
            );
        }
        for (index, (value, rect)) in card.lines.iter().zip(&geometry.lines).enumerate() {
            let rect = view.card(*rect);
            if primary && index == 0 {
                let style = TextStyle::new(12.0 * scale, false);
                let width = (text.measure(value, rect.w, style)[0] + 26.0 * scale).min(rect.w);
                let pill = Rect::new(rect.x, rect.y, width, 22.0 * scale);
                batch.rounded(pill, 11.0 * scale, rgba(colors.high, 1.0), clip);
                text.draw(
                    batch,
                    value,
                    pill.padded(-4.0 * scale),
                    TextStyle {
                        center: true,
                        ..style
                    },
                    rgba(colors.text, 1.0),
                    clip,
                );
            } else {
                let style = TextStyle {
                    lines: 6,
                    ..TextStyle::new(14.0 * scale, false)
                };
                text.draw(
                    batch,
                    value,
                    rect,
                    style,
                    rgba(
                        if card.tone == Tone::Error {
                            colors.error
                        } else {
                            colors.muted
                        },
                        1.0,
                    ),
                    clip,
                );
            }
        }
        for (button, rect) in card.buttons.iter().zip(&geometry.buttons) {
            let rect = view.card(*rect);
            let symbol = action_icon(button);
            let style = match card.id.as_str() {
                "appearance" | "graphics" | "navigation" | "proxy-groups" | "proxy-members"
                | "density" | "tabs" => ButtonStyle::Segment,
                "profile-import" => ButtonStyle::Filled,
                _ if button.selected => ButtonStyle::Tonal,
                _ if matches!(symbol, Some(Icon::Delete)) => ButtonStyle::Destructive,
                _ => ButtonStyle::Outlined,
            };
            draw_button(
                batch,
                text,
                button,
                rect,
                clip,
                scale,
                interaction,
                symbol,
                colors,
                style,
            );
        }
    }

    for (button, rect) in layout.footer_actions(document) {
        let profiles = document.page == Page::Profiles;
        let style = if profiles {
            ButtonStyle::Tonal
        } else if button.selected {
            ButtonStyle::Filled
        } else {
            ButtonStyle::Text
        };
        draw_button(
            batch,
            text,
            button,
            view.chrome(rect),
            page_clip,
            scale,
            interaction,
            if profiles {
                Some(Icon::Add)
            } else {
                action_icon(button)
            },
            colors,
            style,
        );
    }

    let material = document.layout.navigation == NavigationMaterial::Material;
    let material_cell_scale = layout
        .navigation
        .first()
        .map_or(scale, |cell| scale.min(cell.h / 62.0));
    if let Some(shell) = layout.rail.or(layout.bar).filter(|_| !material) {
        let radius = if wide { 26.0 } else { 34.0 } * scale;
        let fill = if wide && !dark { 0xe5e6ed } else { colors.high };
        let accent = if wide && !dark {
            0xcdd6dd
        } else {
            colors.container
        };
        batch.rounded(
            shell.padded(1.0 * scale),
            radius + scale,
            rgba(colors.outline, if dark { 0.52 } else { 0.32 }),
            clip,
        );
        batch.navigation_surface(
            shell,
            radius,
            [rgba(fill, 0.94), rgba(accent, 1.0)],
            scale,
            document.layout.navigation,
            clip,
        );
    } else if let Some(bar) = layout.bar {
        for spread in [6.0, 4.0, 2.0] {
            batch.rounded(
                bar.offset(0.0, 2.0 * scale).padded(spread * scale),
                bar.h * 0.5 + spread * scale,
                rgba(0x000000, if dark { 0.045 } else { 0.024 }),
                clip,
            );
        }
        batch.rounded(
            bar,
            bar.h * 0.5,
            rgba(if dark { colors.high } else { 0xffffff }, 1.0),
            clip,
        );
    }
    if let Some(first) = layout.navigation.first() {
        let step = layout.navigation.get(1).map_or([0.0, 0.0], |second| {
            [second.x - first.x, second.y - first.y]
        });
        let slot = first.offset(
            step[0] * interaction.selection,
            step[1] * interaction.selection,
        );
        let expanded = wide && !layout.compact_rail;
        let pill = if expanded {
            slot.padded(-4.0 * scale)
        } else {
            let width = (slot.w - 4.0 * scale)
                .max(1.0)
                .min(if material { 56.0 } else { 70.0 } * scale);
            let inset = if material {
                6.0 * material_cell_scale
            } else {
                scale
            };
            Rect::new(
                slot.x + (slot.w - width) * 0.5,
                slot.y + inset,
                width,
                if material {
                    32.0 * material_cell_scale
                } else {
                    slot.h - 2.0 * scale
                },
            )
        };
        let selected = if material {
            if dark { 0x8e4900 } else { 0xffd8c2 }
        } else if dark && !wide {
            colors.surface
        } else {
            colors.primary_container
        };
        batch.rounded_gradient(
            pill,
            if material {
                pill.h * 0.5
            } else if wide {
                18.0 * scale
            } else {
                33.0 * scale
            },
            rgba(
                if !material && wide && !dark {
                    0xdce4ee
                } else {
                    selected
                },
                1.0,
            ),
            rgba(selected, 1.0),
            if wide && document.layout.navigation == NavigationMaterial::LiquidGlass {
                8.0 * scale
            } else {
                0.0
            },
            clip.intersection(layout.rail.or(layout.bar).unwrap_or_default())
                .unwrap_or_default(),
        );
    }
    for (index, ((button, rect), page)) in document
        .nav
        .iter()
        .zip(&layout.navigation)
        .zip(Page::ALL)
        .enumerate()
    {
        if rect.padded(1.0).intersection(clip).is_none() {
            continue;
        }
        let lit = interaction
            .navigation_preview
            .map_or(button.selected, |selected| selected == index);
        let ink = if material {
            if lit {
                if dark { 0xffd8c2 } else { 0x351600 }
            } else {
                colors.muted
            }
        } else if lit {
            if dark && !wide {
                colors.tertiary
            } else {
                colors.primary
            }
        } else {
            colors.text
        };
        let symbol = Icon::from(page);
        if wide && !layout.compact_rail {
            draw_button(
                batch,
                text,
                button,
                *rect,
                clip,
                scale,
                interaction,
                Some(symbol),
                colors,
                ButtonStyle::Leading(ink),
            );
        } else {
            state_layer(
                batch,
                *rect,
                clip,
                button,
                ink,
                interaction,
                28.0 * scale,
                scale,
                colors.primary,
            );
            icon(
                batch,
                symbol,
                [
                    rect.x + rect.w * 0.5,
                    rect.y
                        + if material {
                            22.0 * material_cell_scale
                        } else {
                            rect.h * 0.30
                        },
                ],
                if material {
                    0.93 * material_cell_scale
                } else {
                    1.05 * scale
                },
                rgba(ink, 1.0),
                clip,
            );
            let label_top = if material {
                38.0 * material_cell_scale
            } else {
                rect.h * 0.55
            };
            let label_height = rect.h - label_top;
            text.draw(
                batch,
                &button.label,
                Rect::new(rect.x, rect.y + label_top, rect.w, label_height),
                TextStyle {
                    center: true,
                    ..TextStyle::new((12.0 * scale).min(label_height * 0.72), lit)
                },
                rgba(if material && lit { colors.text } else { ink }, 1.0),
                clip,
            );
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn state_layer(
    batch: &mut Batch,
    rect: Rect,
    clip: Rect,
    button: &Button,
    ink: u32,
    interaction: &Interaction<'_>,
    radius: f32,
    scale: f32,
    focus_ink: u32,
) {
    if !button.enabled {
        return;
    }
    let token = Some(button.token.as_str());
    if token == interaction.focus {
        batch.outline(
            rect.padded(3.0 * scale),
            radius + 3.0 * scale,
            2.0 * scale,
            rgba(focus_ink, 1.0),
            clip,
        );
    }
    if token == interaction.pressed || token == interaction.hover {
        batch.rounded(
            rect,
            radius,
            rgba(
                ink,
                if token == interaction.pressed {
                    0.10
                } else {
                    0.08
                },
            ),
            clip,
        );
    }
}

#[derive(Clone, Copy)]
enum ButtonStyle {
    Filled,
    Tonal,
    Outlined,
    Destructive,
    Text,
    Segment,
    Leading(u32),
}

#[allow(clippy::too_many_arguments)]
fn button_face(
    batch: &mut Batch<'_>,
    button: &Button,
    rect: Rect,
    clip: Rect,
    scale: f32,
    interaction: &Interaction<'_>,
    colors: Colors,
    style: ButtonStyle,
) -> [f32; 4] {
    let (fill, ink) = match style {
        ButtonStyle::Filled => (Some(colors.primary), colors.on_primary),
        ButtonStyle::Tonal => (Some(colors.primary_container), colors.on_container),
        ButtonStyle::Segment if button.selected => {
            (Some(colors.primary_container), colors.on_container)
        }
        ButtonStyle::Segment => (Some(colors.high), colors.muted),
        ButtonStyle::Destructive => (None, colors.error),
        ButtonStyle::Leading(ink) => (None, ink),
        ButtonStyle::Outlined | ButtonStyle::Text => (None, colors.primary),
    };
    let radius = if button.enabled && interaction.pressed == Some(button.token.as_str()) {
        12.0 * scale
    } else if matches!(style, ButtonStyle::Leading(_))
        || matches!(style, ButtonStyle::Segment) && !button.selected
    {
        16.0 * scale
    } else {
        rect.h * 0.5
    };
    if let Some(fill) = fill {
        let color = if button.enabled || matches!(style, ButtonStyle::Segment) {
            rgba(fill, if button.enabled { 1.0 } else { 0.78 })
        } else {
            rgba(colors.text, 0.12)
        };
        batch.rounded(rect, radius, color, clip);
    } else if matches!(style, ButtonStyle::Outlined | ButtonStyle::Destructive) {
        batch.outline(
            rect,
            radius,
            scale,
            if button.enabled {
                rgba(colors.outline, 1.0)
            } else {
                rgba(colors.text, 0.12)
            },
            clip,
        );
    }
    state_layer(
        batch,
        rect,
        clip,
        button,
        ink,
        interaction,
        radius,
        scale,
        colors.primary,
    );
    if button.enabled {
        rgba(ink, 1.0)
    } else {
        rgba(colors.text, 0.38)
    }
}

#[allow(clippy::too_many_arguments)]
fn draw_icon_button(
    batch: &mut Batch<'_>,
    button: &Button,
    rect: Rect,
    clip: Rect,
    scale: f32,
    interaction: &Interaction<'_>,
    symbol: Icon,
    colors: Colors,
    style: ButtonStyle,
) {
    let [x, y] = center(rect);
    let side = rect.w.min(rect.h).min(40.0 * scale);
    let face = Rect::new(x - side * 0.5, y - side * 0.5, side, side);
    let ink = button_face(batch, button, face, clip, scale, interaction, colors, style);
    icon(batch, symbol, [x, y], (side / 40.0).min(scale), ink, clip);
}

#[allow(clippy::too_many_arguments)]
fn draw_button(
    batch: &mut Batch,
    text: &mut Text,
    button: &Button,
    rect: Rect,
    clip: Rect,
    scale: f32,
    interaction: &Interaction<'_>,
    symbol: Option<Icon>,
    colors: Colors,
    style: ButtonStyle,
) {
    if rect.intersection(clip).is_none() {
        return;
    }
    let color = button_face(batch, button, rect, clip, scale, interaction, colors, style);
    let leading = matches!(style, ButtonStyle::Leading(_));
    let padding = if leading { 12.0 } else { 10.0 } * scale;
    let icon_width = 20.0 * scale;
    let gap = 8.0 * scale;
    let symbol = symbol.filter(|_| rect.w >= 76.0 * scale);
    let adornment = symbol.map_or(0.0, |_| icon_width + gap);
    let available = (rect.w - 2.0 * padding - adornment).max(1.0);
    let style = TextStyle {
        lines: if rect.h >= 48.0 * scale { 2 } else { 1 },
        ..TextStyle::label(scale)
    };
    let [width, height] = text.measure(&button.label, available, style);
    let start = if leading {
        rect.x + padding
    } else {
        rect.x + ((rect.w - width - adornment) * 0.5).max(padding)
    };
    if let Some(symbol) = symbol {
        icon(
            batch,
            symbol,
            [start + icon_width * 0.5, center(rect)[1]],
            icon_width / 24.0,
            color,
            clip,
        );
    }
    text.draw(
        batch,
        &button.label,
        Rect::new(
            start + adornment,
            rect.y + (rect.h - height).max(0.0) * 0.5,
            available,
            height,
        ),
        style,
        color,
        rect.intersection(clip).unwrap_or_default(),
    );
}

fn center(rect: Rect) -> [f32; 2] {
    [rect.x + rect.w * 0.5, rect.y + rect.h * 0.5]
}

pub(super) fn button_has_icon(button: &Button) -> bool {
    action_icon(button).is_some()
}

fn action_icon(button: &Button) -> Option<Icon> {
    #[cfg(target_os = "android")]
    if button.has_action_kind(Action::AndroidVpn) {
        return Some(Icon::Shield);
    }
    [
        (Action::Import, Icon::Add),
        (Action::ImportSubscription, Icon::Link),
        (Action::Start, Icon::Play),
        (Action::Stop, Icon::Stop),
        (Action::Rules, Icon::Rules),
        (Action::RefreshProfile(0), Icon::Refresh),
        (Action::ActivateProfile(0), Icon::Check),
        (Action::AskRemoveProfile(0), Icon::Delete),
        (Action::ConfirmRemoveProfile(0), Icon::Delete),
        (Action::ClearDns, Icon::Delete),
        (Action::DashboardSave, Icon::Check),
        (Action::CancelDiagnostic, Icon::Close),
    ]
    .into_iter()
    .find_map(|(action, icon)| button.has_action_kind(action).then_some(icon))
}
