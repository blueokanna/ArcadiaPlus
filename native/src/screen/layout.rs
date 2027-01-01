use taffy::prelude::*;

use crate::appearance::NavigationMaterial;
use crate::model::Page;
use crate::presentation::{Button, Card, Document, Tone};
use crate::renderer::batch::Rect;
use crate::renderer::text::{Text, TextStyle};

use super::paint::button_has_icon;

mod panels;

pub(crate) struct Layout {
    pub area: Rect,
    pub page_area: Rect,
    pub sheet: Option<Rect>,
    pub backdrop: Option<Box<Layout>>,
    pub scale: f32,
    pub rail: Option<Rect>,
    pub compact_rail: bool,
    pub bar: Option<Rect>,
    pub brand: Option<Rect>,
    pub navigation: Vec<Rect>,
    pub heading: Rect,
    heading_actions: [Option<Rect>; 3],
    footer: Vec<Rect>,
    pub content: Rect,
    pub cards: Vec<CardLayout>,
    pub scroll_limit: f32,
}

#[derive(Clone, Copy, Default, PartialEq)]
pub(crate) struct ViewPosition {
    pub x: f32,
    pub scroll: f32,
}

impl ViewPosition {
    pub fn chrome(self, rect: Rect) -> Rect {
        rect.offset(self.x, 0.0)
    }

    pub fn card(self, rect: Rect) -> Rect {
        rect.offset(self.x, -self.scroll)
    }
}

pub(crate) struct CardLayout {
    pub bounds: Rect,
    pub title: Option<Rect>,
    pub lines: Vec<Rect>,
    pub buttons: Vec<Rect>,
    pub tiles: Vec<Rect>,
}

impl Layout {
    pub fn underlay<'a>(
        &'a self,
        document: &'a Document,
        backdrop_scroll: f32,
    ) -> Option<(&'a Document, &'a Layout, f32)> {
        let (document, layout) = document.backdrop.as_deref().zip(self.backdrop.as_deref())?;
        Some((
            document,
            layout,
            backdrop_scroll.min(layout.scroll_limit).round(),
        ))
    }

    pub fn hit<'a>(
        &'a self,
        document: &'a Document,
        view: ViewPosition,
        point: [f32; 2],
    ) -> Option<&'a Button> {
        self.visible_buttons(document, view)
            .find(|(button, rect)| button.enabled && rect.contains(point))
            .map(|(button, _)| button)
            .or_else(|| {
                self.sheet.filter(|sheet| !sheet.contains(point))?;
                document.back.as_ref().filter(|button| button.enabled)
            })
    }

    pub fn changed_cards(
        &self,
        before: &Document,
        after: &Document,
        view: ViewPosition,
        backdrop_scroll: f32,
    ) -> Option<Rect> {
        let backdrop = before.backdrop.as_deref().and_then(|before| {
            let (after, layout, scroll) = self.underlay(after, backdrop_scroll)?;
            layout.changed_cards(
                before,
                after,
                ViewPosition { x: 0.0, scroll },
                backdrop_scroll,
            )
        });
        backdrop
            .into_iter()
            .chain(
                before
                    .cards
                    .iter()
                    .zip(&after.cards)
                    .zip(&self.cards)
                    .filter(|((old, new), _)| {
                        new.tone != Tone::Chart
                            && (old != new
                                || new.id == "exit"
                                    && before.exit_coordinates != after.exit_coordinates)
                    })
                    .filter_map(|(_, card)| {
                        view.card(card.bounds)
                            .padded(1.0)
                            .intersection(self.content)
                    }),
            )
            .reduce(Rect::union)
    }

    pub fn heading_text(&self, document: &Document) -> &'static str {
        if document.page == Page::Overview && self.rail.is_none() {
            "ArcadiaPro"
        } else {
            document.title
        }
    }

    pub fn visible_buttons<'a>(
        &'a self,
        document: &'a Document,
        view: ViewPosition,
    ) -> impl Iterator<Item = (&'a Button, Rect)> {
        document
            .nav
            .iter()
            .zip(self.navigation.iter().copied())
            .chain(
                self.heading_actions(document)
                    .filter_map(move |(button, rect)| {
                        view.chrome(rect)
                            .intersection(self.page_area)
                            .map(|rect| (button, rect))
                    }),
            )
            .chain(
                document
                    .cards
                    .iter()
                    .zip(&self.cards)
                    .flat_map(move |(card, layout)| {
                        card.buttons.iter().zip(&layout.buttons).filter_map(
                            move |(button, rect)| {
                                self.visible_card(view, *rect).map(|rect| (button, rect))
                            },
                        )
                    }),
            )
            .chain(
                self.footer_actions(document)
                    .filter_map(move |(button, rect)| {
                        view.chrome(rect)
                            .intersection(self.page_area)
                            .map(|rect| (button, rect))
                    }),
            )
    }

    pub fn navigation_damage(&self) -> Option<Rect> {
        self.rail
            .or(self.bar.map(|bar| bar.padded(8.0 * self.scale)))
    }

    pub fn visible_card(&self, view: ViewPosition, rect: Rect) -> Option<Rect> {
        let bounds = view.card(rect).intersection(self.content)?;
        if let Some(bar) = self.bar
            && bounds.intersection(bar).is_some()
        {
            // Expose the visible portion of controls behind the floating bar.
            return bounds.intersection(Rect::new(
                self.content.x,
                self.content.y,
                self.content.w,
                bar.y - self.content.y,
            ));
        }
        Some(bounds)
    }

    pub fn heading_actions<'a>(
        &self,
        document: &'a Document,
    ) -> impl Iterator<Item = (&'a Button, Rect)> + use<'a> {
        [
            document.back.as_ref(),
            document.configure.as_ref(),
            document.refresh.as_ref(),
        ]
        .into_iter()
        .zip(self.heading_actions)
        .filter_map(|(button, rect)| button.zip(rect))
    }

    pub fn footer_actions<'a>(
        &'a self,
        document: &'a Document,
    ) -> impl Iterator<Item = (&'a Button, Rect)> {
        document.footer.iter().zip(self.footer.iter().copied())
    }

    pub fn build(
        document: &Document,
        text: &mut Text,
        area: Rect,
        scale: f32,
    ) -> Result<Self, String> {
        let screen = area;
        let sheet = document.backdrop.as_ref().map(|_| {
            let width = screen.w.min(560.0 * scale);
            let height = match document.page {
                Page::ProfileImport
                    if document.cards.iter().any(|card| card.buttons.len() == 5) =>
                {
                    if width < 356.0 * scale { 368.0 } else { 304.0 }
                }
                Page::ProfileImport if width < 340.0 * scale => 256.0,
                Page::ProfileImport => 224.0,
                Page::ThemeMode => 250.0,
                _ => 620.0,
            } * scale;
            let height = (screen.h * 0.8).min(height);
            Rect::new(
                screen.x + (screen.w - width) * 0.5,
                screen.bottom() - height,
                width,
                height,
            )
        });
        let area = sheet.unwrap_or(screen);
        let top = if sheet.is_some() { 72.0 } else { 64.0 } * scale;
        let desktop = cfg!(feature = "desktop");
        let has_navigation = !document.nav.is_empty();
        let rail_visible = has_navigation
            && !document.layout.bottom_navigation
            && area.w >= 600.0 * scale
            && (desktop || area.w >= area.h);
        let compact_rail = rail_visible && area.w < 1000.0 * scale;
        let rail_width = if !rail_visible {
            0.0
        } else if compact_rail {
            88.0 * scale
        } else {
            224.0 * scale
        };
        let material = document.layout.navigation == NavigationMaterial::Material;
        let bar_height = if material { 70.0 } else { 68.0 } * scale;
        let bar_lift = (12.0 * scale).min(((area.h - bar_height - 20.0 * scale) * 0.4).max(0.0));
        let nav_height = if rail_visible || !has_navigation {
            0.0
        } else {
            bar_height + bar_lift + 4.0 * scale
        };
        let available_width = (area.w - rail_width) / scale;
        let gutter = if available_width < 600.0 {
            12.0
        } else if available_width < 1000.0 {
            16.0
        } else {
            24.0
        } * scale;
        let max_column = match document.page {
            Page::Profiles => 1080.0,
            Page::Proxies => 1152.0,
            Page::NavigationAppearance | Page::NetworkSettings | Page::About => 648.0,
            _ => 1480.0,
        } * scale;
        let column = (area.w - rail_width - 2.0 * gutter).clamp(1.0, max_column);
        let gap = if document.page == Page::Overview && document.layout.compact {
            8.0
        } else {
            12.0
        } * scale;
        let paired = document.page == Page::Overview && column >= 844.0 * scale;
        let pairs = if paired {
            let position = |id| document.cards.iter().position(|card| card.id == id);
            [
                ("engine", "chart"),
                ("quick", "services"),
                ("exit", "speed"),
            ]
            .into_iter()
            .filter_map(|(left, right)| position(left).zip(position(right)))
            .collect::<Vec<_>>()
        } else if document.page == Page::Profiles && column >= 840.0 * scale {
            let profiles: Vec<_> = document
                .cards
                .iter()
                .enumerate()
                .filter(|(_, card)| card.id.starts_with("profile/"))
                .map(|(index, _)| index)
                .collect();
            profiles
                .chunks_exact(2)
                .map(|pair| (pair[0], pair[1]))
                .collect()
        } else {
            Vec::new()
        };
        let column_x = area.x + rail_width + (area.w - rail_width - column) / 2.0;
        let page_area = Rect::new(area.x + rail_width, area.y, area.w - rail_width, area.h);
        let action_bounds = |trailing: bool| {
            let width = (48.0 * scale).min(column * 0.25);
            let x = if trailing {
                column_x + column - width
            } else {
                column_x
            };
            Rect::new(x, area.y + 6.0 * scale, width, 48.0 * scale)
        };
        let back = document
            .back
            .as_ref()
            .filter(|_| sheet.is_none())
            .map(|_| action_bounds(false));
        let refresh = document.refresh.as_ref().map(|_| action_bounds(true));
        let configure = document.configure.as_ref().map(|_| {
            let rect = action_bounds(true);
            rect.offset(refresh.map_or(0.0, |refresh| -refresh.w - gap), 0.0)
        });
        let left = back.map_or(0.0, |rect| rect.w + gap);
        let right =
            refresh.map_or(0.0, |rect| rect.w + gap) + configure.map_or(0.0, |rect| rect.w + gap);
        let heading = Rect::new(
            column_x + left,
            area.y + if sheet.is_some() { 25.0 } else { 8.0 } * scale,
            (column - left - right).max(0.0),
            44.0 * scale,
        );
        let footer_height = if document.footer.is_empty() {
            0.0
        } else {
            64.0 * scale
        };
        let floating_action = document.page == Page::Profiles;
        let scroll_footer = if floating_action { footer_height } else { 0.0 };
        let content = Rect::new(
            column_x,
            area.y + top,
            column,
            (area.h - top - (footer_height - scroll_footer)).max(0.0),
        );
        let footer = {
            let gap = 8.0 * scale;
            let count = document.footer.len();
            let available =
                ((column - gap * count.saturating_sub(1) as f32) / count.max(1) as f32).max(1.0);
            let mut right = column_x + column;
            let mut result: Vec<_> = document
                .footer
                .iter()
                .rev()
                .map(|button| {
                    let padding = if floating_action || button_has_icon(button) {
                        54.0
                    } else {
                        32.0
                    } * scale;
                    let [label, _] =
                        text.measure(&button.label, available, TextStyle::label(scale));
                    let width = (label.ceil() + padding).clamp(1.0, available);
                    let bounds = Rect::new(
                        right - width,
                        area.bottom()
                            - 54.0 * scale
                            - if floating_action { nav_height } else { 0.0 },
                        width,
                        48.0 * scale,
                    );
                    right -= width + gap;
                    bounds
                })
                .collect();
            result.reverse();
            result
        };
        let rail_top = 92.0;
        let rail_margin = if compact_rail { 6.0 } else { 12.0 } * scale;
        let rail_step = ((area.h / scale - rail_top - 12.0) / document.nav.len().max(1) as f32)
            .clamp(1.0, if compact_rail { 66.0 } else { 56.0 });
        let rail = rail_visible.then(|| {
            Rect::new(
                area.x + rail_margin,
                area.y + rail_top * scale,
                rail_width - 2.0 * rail_margin,
                (document.nav.len() as f32 * rail_step + 8.0) * scale,
            )
        });
        let brand = rail_visible.then(|| {
            Rect::new(
                area.x + if compact_rail { 24.0 } else { 20.0 } * scale,
                area.y + 24.0 * scale,
                if compact_rail {
                    40.0 * scale
                } else {
                    rail_width - 32.0 * scale
                },
                40.0 * scale,
            )
        });
        let bar = (!rail_visible && has_navigation).then(|| {
            let max_width = if desktop { 520.0 } else { 456.0 } * scale;
            let width = (area.w - 32.0 * scale).clamp(1.0, max_width);
            Rect::new(
                area.x + (area.w - width) * 0.5,
                area.bottom() - bar_height - bar_lift,
                width,
                bar_height,
            )
        });
        let bar_padding = if material { 8.0 } else { 4.0 } * scale;
        let bar_slot = bar.map_or(0.0, |bar| {
            (bar.w - 2.0 * bar_padding).max(1.0) / document.nav.len().max(1) as f32
        });
        let navigation = document
            .nav
            .iter()
            .enumerate()
            .map(|(index, _)| {
                if let Some(rail) = rail {
                    Rect::new(
                        rail.x + 4.0 * scale,
                        rail.y + (4.0 + index as f32 * rail_step) * scale,
                        rail.w - 8.0 * scale,
                        rail_step * scale,
                    )
                } else {
                    let bar = bar.unwrap_or_default();
                    Rect::new(
                        bar.x + bar_padding + index as f32 * bar_slot,
                        bar.y + 4.0 * scale,
                        bar_slot,
                        bar.h - 8.0 * scale,
                    )
                }
            })
            .collect();

        let mut tree = TaffyTree::<()>::new();
        let mut cards = Vec::with_capacity(document.cards.len());
        let mut children = Vec::with_capacity(document.cards.len());
        let mut dashboard = Vec::with_capacity(document.cards.len());
        for (index, card) in document.cards.iter().enumerate() {
            let card_width = if pairs
                .iter()
                .any(|&(left, right)| left == index || right == index)
            {
                (column - gap) * 0.5
            } else {
                column
            };
            let panel = panels::build(card, text, card_width, scale)
                .or_else(|| dashboard_panel(card, text, card_width, scale, paired));
            if panel.is_some() || card.tone == Tone::Chart {
                let node = tree
                    .new_leaf(Style {
                        size: Size {
                            width: length(card_width),
                            height: length(panel.as_ref().map_or_else(
                                || document.traffic_layout.height(card_width, scale),
                                |geometry| geometry.bounds.h,
                            )),
                        },
                        ..Style::default()
                    })
                    .map_err(|error| error.to_string())?;
                children.push(node);
                cards.push((node, None, Vec::new(), None, Vec::new()));
                dashboard.push(panel);
                continue;
            }
            dashboard.push(None);
            let pad = 16.0 * scale;
            let available = (card_width - 2.0 * pad).max(1.0);
            let mut rows = Vec::new();
            let mut row = |value: &str, size: f32, bold: bool, lines: u8| {
                let style = TextStyle {
                    lines,
                    ..TextStyle::new(size * scale, bold)
                };
                let [_, height] = text.measure(value, available, style);
                tree.new_leaf(Style {
                    size: Size {
                        width: percent(1.0),
                        height: length(height),
                    },
                    ..Style::default()
                })
                .map_err(|error| error.to_string())
            };
            let title = if card.title.is_empty() {
                None
            } else {
                Some(row(&card.title, 19.0, true, 3)?)
            };
            rows.extend(title);
            let lines: Vec<_> = card
                .lines
                .iter()
                .map(|line| row(line, 14.0, false, 6))
                .collect::<Result<_, _>>()?;
            rows.extend(&lines);

            let columns = button_columns(card, available / scale);
            let button_gap = if columns.is_some() { 4.0 } else { 8.0 } * scale;
            let mut buttons = Vec::with_capacity(card.buttons.len());
            for button in &card.buttons {
                let width = columns.map_or_else(
                    || {
                        let width =
                            text.measure(&button.label, available, TextStyle::label(scale))[0];
                        let pad = if button_has_icon(button) { 58.0 } else { 32.0 } * scale;
                        (width.ceil() + pad).max(56.0 * scale).min(available)
                    },
                    |columns| (available - (columns - 1.0) * button_gap) / columns,
                );
                buttons.push(
                    tree.new_leaf(Style {
                        size: Size {
                            width: length(width.max(1.0)),
                            height: length(
                                if card.id == "proxy-members" {
                                    56.0
                                } else {
                                    48.0
                                } * scale,
                            ),
                        },
                        flex_shrink: 0.0,
                        ..Style::default()
                    })
                    .map_err(|error| error.to_string())?,
                );
            }
            let button_row = if buttons.is_empty() {
                None
            } else {
                let row = tree
                    .new_with_children(
                        Style {
                            flex_wrap: FlexWrap::Wrap,
                            gap: Size {
                                width: length(button_gap),
                                height: length(if columns.is_some() {
                                    button_gap
                                } else {
                                    7.0 * scale
                                }),
                            },
                            ..Style::default()
                        },
                        &buttons,
                    )
                    .map_err(|error| error.to_string())?;
                rows.push(row);
                Some(row)
            };
            let node = tree
                .new_with_children(
                    Style {
                        size: Size {
                            width: length(card_width),
                            height: auto(),
                        },
                        flex_direction: FlexDirection::Column,
                        padding: taffy::geometry::Rect {
                            left: length(pad),
                            right: length(pad),
                            top: length(pad),
                            bottom: length(pad),
                        },
                        gap: Size {
                            width: length(0.0),
                            height: length(6.0 * scale),
                        },
                        ..Style::default()
                    },
                    &rows,
                )
                .map_err(|error| error.to_string())?;
            children.push(node);
            cards.push((node, title, lines, button_row, buttons));
        }
        let mut parents = vec![None; children.len()];
        let mut rows = Vec::with_capacity(children.len());
        for (index, &node) in children.iter().enumerate() {
            if let Some(&(_, right)) = pairs.iter().find(|&&(left, _)| left == index) {
                let row = tree
                    .new_with_children(
                        Style {
                            gap: Size {
                                width: length(gap),
                                height: length(0.0),
                            },
                            ..Style::default()
                        },
                        &[node, children[right]],
                    )
                    .map_err(|error| error.to_string())?;
                parents[index] = Some(row);
                parents[right] = Some(row);
                rows.push(row);
            } else if parents[index].is_none() {
                rows.push(node);
            }
        }
        let root = tree
            .new_with_children(
                Style {
                    size: Size {
                        width: length(column),
                        height: auto(),
                    },
                    flex_direction: FlexDirection::Column,
                    gap: Size {
                        width: length(0.0),
                        height: length(gap),
                    },
                    ..Style::default()
                },
                &rows,
            )
            .map_err(|error| error.to_string())?;
        tree.compute_layout(
            root,
            Size {
                width: AvailableSpace::Definite(column),
                height: AvailableSpace::MaxContent,
            },
        )
        .map_err(|error| error.to_string())?;
        let bounds = |node| {
            let node = tree.layout(node).map_err(|error| error.to_string())?;
            Ok::<_, String>(Rect::new(
                node.location.x,
                node.location.y,
                node.size.width,
                node.size.height,
            ))
        };
        let cards = cards
            .into_iter()
            .zip(parents)
            .zip(dashboard)
            .zip(&document.cards)
            .map(
                |((((node, title, lines, row, buttons), parent), panel), document_card)| {
                    let mut card = bounds(node)?.offset(content.x, content.y);
                    if let Some(parent) = parent {
                        let parent = bounds(parent)?;
                        card = card.offset(parent.x, parent.y);
                        card.h = parent.h;
                    }
                    if let Some(mut panel) = panel {
                        if document_card.tone == Tone::Empty {
                            let room = (content.bottom() - nav_height - card.y).max(0.0);
                            card.y += ((room - card.h) * 0.5).max(0.0);
                        }
                        let move_rect = |rect: Rect| rect.offset(card.x, card.y);
                        panel.bounds = card;
                        panel.title = panel.title.map(move_rect);
                        for rect in panel
                            .lines
                            .iter_mut()
                            .chain(&mut panel.buttons)
                            .chain(&mut panel.tiles)
                        {
                            *rect = move_rect(*rect);
                        }
                        return Ok(panel);
                    }
                    let title = title
                        .map(bounds)
                        .transpose()?
                        .map(|rect| rect.offset(card.x, card.y));
                    let lines = lines
                        .into_iter()
                        .map(|node| bounds(node).map(|rect| rect.offset(card.x, card.y)))
                        .collect::<Result<_, _>>()?;
                    let row = row
                        .map(bounds)
                        .transpose()?
                        .unwrap_or_default()
                        .offset(card.x, card.y);
                    let buttons = buttons
                        .into_iter()
                        .map(|node| bounds(node).map(|rect| rect.offset(row.x, row.y)))
                        .collect::<Result<_, _>>()?;
                    Ok(CardLayout {
                        bounds: card,
                        title,
                        lines,
                        buttons,
                        tiles: Vec::new(),
                    })
                },
            )
            .collect::<Result<Vec<_>, String>>()?;
        let scroll_limit =
            (bounds(root)?.h - content.h + nav_height + scroll_footer + 12.0 * scale).max(0.0);
        let backdrop = document
            .backdrop
            .as_deref()
            .map(|document| Self::build(document, text, screen, scale).map(Box::new))
            .transpose()?;
        Ok(Self {
            area: screen,
            page_area,
            sheet,
            backdrop,
            scale,
            rail,
            compact_rail,
            bar,
            brand,
            navigation,
            heading,
            heading_actions: [back, configure, refresh],
            footer,
            content,
            cards,
            scroll_limit,
        })
    }
}

fn button_columns(card: &Card, width: f32) -> Option<f32> {
    let count = card.buttons.len();
    match card.id.as_str() {
        "dashboard-sections" => Some(1.0),
        "proxy-members" => Some(((width + 12.0) / 152.0).floor().clamp(1.0, 4.0)),
        "appearance" | "graphics" | "navigation" | "density" | "tabs" if count > 1 => {
            let horizontal = if count == 2 {
                260.0
            } else if count == 3 {
                360.0
            } else {
                480.0
            };
            Some(if width >= horizontal {
                count as f32
            } else if count >= 4 && width >= 248.0 {
                2.0
            } else {
                1.0
            })
        }
        _ => None,
    }
}

fn dashboard_panel(
    card: &Card,
    text: &mut Text,
    width: f32,
    scale: f32,
    paired: bool,
) -> Option<CardLayout> {
    let width = width / scale;
    let pad = 16.0;
    let inside = (width - 2.0 * pad).max(1.0);
    let rect = |x, y, w, h| Rect::new(x * scale, y * scale, w * scale, h * scale);
    let line = |y, h| rect(pad, y, inside, h);
    let slot = |index: usize, count: usize, gap: f32, y, height| {
        let w = ((inside - (count - 1) as f32 * gap) / count as f32).max(1.0);
        rect(pad + index as f32 * (w + gap), y, w, height)
    };
    let circle = rect(width - 64.0, 16.0, 48.0, 48.0);
    let mut geometry = CardLayout {
        bounds: Rect::default(),
        title: Some(line(20.0, 32.0)),
        lines: Vec::new(),
        buttons: Vec::new(),
        tiles: Vec::new(),
    };
    let height = match card.id.as_str() {
        "engine" => {
            let symbol = paired && width >= 480.0;
            let action_label = text.measure(
                &card.buttons[0].label,
                width * scale,
                TextStyle::label(scale),
            )[0] / scale;
            let action = (action_label + 52.0).max(116.0).min(inside * 0.45);
            let top = if paired { 26.0 } else { 15.0 };
            let action_x = width - pad - action;
            let title_x = pad + if symbol { 70.0 } else { 0.0 };
            let label_w = (action_x - title_x - 8.0).max(1.0);
            let title = text.measure(
                &card.title,
                label_w * scale,
                TextStyle::new(22.0 * scale, true),
            )[0] / scale;
            let status = text.measure(
                &card.lines[0],
                label_w * scale,
                TextStyle::new(12.0 * scale, false),
            )[0] / scale
                + 31.0;
            let inline = title + status + 8.0 <= label_w;
            geometry.title = Some(rect(title_x, top + 2.0, label_w, 31.0));
            geometry.lines = vec![
                rect(
                    if inline {
                        title_x + title + 8.0
                    } else {
                        title_x
                    },
                    top + if inline { 6.0 } else { 32.0 },
                    status.min(label_w),
                    24.0,
                ),
                rect(
                    title_x,
                    top + if inline { 34.0 } else { 59.0 },
                    (width - pad - title_x).max(1.0),
                    20.0,
                ),
            ];
            geometry.buttons.push(rect(action_x, top, action, 52.0));
            let memory_y = if paired {
                110.0
            } else if inline {
                79.0
            } else {
                103.0
            };
            geometry.tiles.push(line(memory_y, 82.0));
            memory_y + 96.0
        }
        "quick" => {
            let modes = card.routing_mode_count();
            let columns = if inside >= if modes == 2 { 240.0 } else { 300.0 } {
                modes
            } else {
                1
            };
            geometry.buttons.extend((0..modes).map(|i| {
                slot(
                    i % columns,
                    columns,
                    4.0,
                    58.0 + 60.0 * (i / columns) as f32,
                    56.0,
                )
            }));
            let details_y = 62.0 + 60.0 * modes.div_ceil(columns) as f32;
            geometry
                .buttons
                .push(rect(pad, details_y, inside.min(178.0), 48.0));
            let switches = card.buttons.len() - modes - 1;
            if cfg!(target_os = "android") && switches == 1 && inside >= 280.0 {
                let split = (inside * 0.52).min(178.0);
                geometry.buttons[modes] = rect(pad, details_y, split, 48.0);
                geometry.buttons.push(rect(
                    pad + split + 8.0,
                    details_y,
                    inside - split - 8.0,
                    48.0,
                ));
                details_y + 62.0
            } else if switches > 0 {
                let columns = if inside >= 360.0 { switches } else { 1 };
                geometry.buttons.extend((0..switches).map(|index| {
                    let y = details_y + 54.0 + 70.0 * (index / columns) as f32;
                    slot(index % columns, columns, 8.0, y, 62.0)
                }));
                details_y + 62.0 + 70.0 * switches.div_ceil(columns) as f32
            } else {
                let x = if inside >= 305.0 { 180.0 } else { 0.0 };
                geometry.lines.push(rect(
                    pad + x,
                    details_y + if x > 0.0 { 10.0 } else { 48.0 },
                    inside - x,
                    28.0,
                ));
                details_y + if x > 0.0 { 61.0 } else { 88.0 }
            }
        }
        "services" => {
            geometry.buttons.push(circle);
            geometry.lines.push(line(77.0, 27.0));
            geometry
                .tiles
                .extend((0..8).map(|i| slot(i % 4, 4, 8.0, 118.0 + (i / 4) as f32 * 68.0, 60.0)));
            262.0
        }
        "exit" => {
            geometry.buttons.push(circle);
            let globe_width = (inside * 0.42).min(156.0);
            let caption_width = (inside - globe_width - 12.0).max(1.0);
            let details_y = (80.0 + globe_width).max(180.0);
            geometry.tiles.push(rect(
                pad + inside - globe_width,
                72.0,
                globe_width,
                globe_width,
            ));
            geometry.lines.extend([
                rect(pad, 78.0, caption_width, 58.0),
                rect(pad, 138.0, caption_width, 38.0),
                line(details_y, 60.0),
                line(details_y + 64.0, 60.0),
            ]);
            for button in card.buttons.iter().skip(1) {
                let row =
                    usize::from(button.has_action_kind(crate::presentation::Action::CopyExitV6));
                geometry.buttons.push(rect(
                    width - pad - 48.0,
                    details_y + row as f32 * 64.0 + 6.0,
                    48.0,
                    48.0,
                ));
            }
            let footer_y = details_y + 134.0;
            if inside >= 295.0 {
                geometry.lines.extend([
                    rect(pad, footer_y, inside * 0.68, 64.0),
                    rect(
                        pad + inside * 0.68 + 8.0,
                        footer_y,
                        inside * 0.32 - 8.0,
                        64.0,
                    ),
                ]);
                footer_y + 80.0
            } else {
                geometry
                    .lines
                    .extend([line(footer_y, 60.0), line(footer_y + 64.0, 54.0)]);
                footer_y + 134.0
            }
        }
        "speed" => {
            geometry
                .buttons
                .extend((0..2).map(|i| slot(i, 2, 8.0, 86.0, 48.0)));
            geometry
                .tiles
                .extend((0..2).map(|i| slot(i, 2, 8.0, 169.0, 79.0)));
            geometry
                .lines
                .extend((0..3).map(|i| line(260.0 + i as f32 * 24.0, 22.0)));
            350.0
        }
        _ => return None,
    };
    geometry.bounds = rect(0.0, 0.0, width, height);
    Some(geometry)
}

#[cfg(all(test, feature = "desktop"))]
mod tests {
    use std::sync::Arc;

    use super::*;
    use crate::model::App;
    use crate::session::ChartData;

    #[test]
    fn dashboard_pairs_cards_on_wide_surfaces_and_stacks_them_on_phones() {
        let directory = tempfile::tempdir().unwrap();
        let app = App::new(directory.path().into(), Arc::new(|| {})).unwrap();
        let doc = Document::new(&app, &ChartData::default());
        let mut text = Text::new();
        let wide = Layout::build(&doc, &mut text, Rect::new(0.0, 0.0, 1440.0, 960.0), 1.0).unwrap();
        for [left, right] in [[0, 3], [1, 2], [4, 5]] {
            let (left, right) = (wide.cards[left].bounds, wide.cards[right].bounds);
            assert_eq!(left.y, right.y);
            assert_eq!(left.h, right.h);
            assert!(left.right() < right.x);
        }
        assert!(wide.rail.is_some());

        let portrait = Rect::new(0.0, 141.0, 1272.0, 2520.0);
        let phone = Layout::build(&doc, &mut text, portrait, 3.5).unwrap();
        assert!(phone.rail.is_none());
        assert_eq!(phone.cards[2].tiles.len(), 8);
        assert!(
            phone
                .cards
                .windows(2)
                .all(|row| row[0].bounds.bottom() < row[1].bounds.y)
        );
        assert!(phone.bar.unwrap().y < phone.content.bottom());
        for (_, bounds) in phone.visible_buttons(&doc, ViewPosition::default()) {
            assert!(bounds.x >= portrait.x && bounds.right() <= portrait.right());
            assert!(bounds.y >= portrait.y && bounds.bottom() <= portrait.bottom());
        }
        app.shutdown();
    }
}
