use taffy::prelude::*;

use crate::model::Page;
use crate::presentation::{Button, Document, Tone};
use crate::renderer::batch::Rect;
use crate::renderer::text::{Text, TextStyle};

pub(crate) struct Layout {
    pub area: Rect,
    pub scale: f32,
    pub rail: Option<Rect>,
    pub bar: Option<Rect>,
    pub brand: Option<Rect>,
    pub navigation: Vec<Rect>,
    pub heading: Rect,
    heading_actions: [Option<Rect>; 2],
    pub content: Rect,
    pub cards: Vec<CardLayout>,
    pub scroll_limit: f32,
}

pub(crate) struct CardLayout {
    pub bounds: Rect,
    pub title: Option<Rect>,
    pub lines: Vec<Rect>,
    pub buttons: Vec<Rect>,
}

impl Layout {
    pub fn heading_text(&self, document: &Document) -> &'static str {
        if document.page == Page::Overview && self.rail.is_none() { "ArcadiaPro" } else { document.title }
    }

    pub fn visible_buttons<'a>(
        &'a self,
        document: &'a Document,
        scroll: f32,
    ) -> impl Iterator<Item = (&'a Button, Rect)> {
        document.nav.iter().zip(self.navigation.iter().copied())
            .chain(self.heading_actions(document))
            .chain(document.cards.iter().zip(&self.cards).flat_map(move |(card, layout)| {
                card.buttons.iter().zip(&layout.buttons).filter_map(move |(button, rect)| {
                    rect.offset(0.0, -scroll).intersection(self.content).map(|rect| (button, rect))
                })
            }))
    }

    pub fn heading_actions<'a>(
        &self,
        document: &'a Document,
    ) -> impl Iterator<Item = (&'a Button, Rect)> + use<'a> {
        [document.back.as_ref(), document.refresh.as_ref()]
            .into_iter()
            .zip(self.heading_actions)
            .filter_map(|(button, rect)| button.zip(rect))
    }

    pub fn build(
        document: &Document,
        text: &mut Text,
        area: Rect,
        scale: f32,
    ) -> Result<Self, String> {
        let wide = area.w >= 720.0 * scale;
        let rail_width = if !wide {
            0.0
        } else if area.w >= 1000.0 * scale {
            224.0 * scale
        } else {
            166.0 * scale
        };
        let nav_height = if wide { 0.0 } else { 76.0 * scale };
        let available_width = (area.w - rail_width) / scale;
        let gutter = if available_width < 600.0 {
            12.0
        } else if available_width < 1000.0 {
            16.0
        } else {
            24.0
        } * scale;
        let max_column = 1480.0 * scale;
        let column = (area.w - rail_width - 2.0 * gutter).clamp(1.0, max_column);
        let gap = 12.0 * scale;
        let dashboard_pair = if document.page == Page::Overview && column >= 844.0 * scale {
            let engine = document.cards.iter().position(|card| card.id == "engine");
            let traffic = document
                .cards
                .iter()
                .position(|card| card.tone == Tone::Chart);
            engine
                .zip(traffic)
                .map(|(engine, traffic)| [engine, traffic])
        } else {
            None
        };
        let column_x = area.x + rail_width + (area.w - rail_width - column) / 2.0;
        let action_bounds = |button: &Button, trailing: bool, text: &mut Text| {
            let [label, _] =
                text.measure(&button.label, column, TextStyle::new(14.0 * scale, true));
            let width = (label + 28.0 * scale).min(column * 0.4);
            let x = if trailing {
                column_x + column - width
            } else {
                column_x
            };
            Rect::new(x, area.y + 8.0 * scale, width, 42.0 * scale)
        };
        let back = document
            .back
            .as_ref()
            .map(|button| action_bounds(button, false, text));
        let refresh = document
            .refresh
            .as_ref()
            .map(|button| action_bounds(button, true, text));
        let left = back.map_or(0.0, |rect| rect.w + gap);
        let right = refresh.map_or(0.0, |rect| rect.w + gap);
        let heading = Rect::new(
            column_x + left,
            area.y + 8.0 * scale,
            (column - left - right).max(0.0),
            44.0 * scale,
        );
        let content = Rect::new(
            column_x,
            area.y + 64.0 * scale,
            column,
            (area.h - nav_height - 64.0 * scale).max(0.0),
        );
        let rail = wide.then(|| {
            Rect::new(
                area.x + 12.0 * scale,
                area.y + 92.0 * scale,
                rail_width - 24.0 * scale,
                (document.nav.len() as f32 * 55.0 + 12.0) * scale,
            )
        });
        let brand = wide.then(|| {
            Rect::new(
                area.x + 20.0 * scale,
                area.y + 24.0 * scale,
                rail_width - 32.0 * scale,
                40.0 * scale,
            )
        });
        let bar = (!wide).then(|| {
            Rect::new(
                area.x + 14.0 * scale,
                area.bottom() - 74.0 * scale,
                (area.w - 28.0 * scale).max(1.0),
                68.0 * scale,
            )
        });
        let bar_slot = bar.map_or(0.0, |bar| bar.w / document.nav.len().max(1) as f32);
        let navigation = document
            .nav
            .iter()
            .enumerate()
            .map(|(index, _)| {
                if let Some(rail) = rail {
                    Rect::new(
                        rail.x + 4.0 * scale,
                        rail.y + (8.0 + index as f32 * 55.0) * scale,
                        rail.w - 8.0 * scale,
                        48.0 * scale,
                    )
                } else {
                    let bar = bar.unwrap_or_default();
                    Rect::new(
                        bar.x + index as f32 * bar_slot,
                        bar.y + 3.0 * scale,
                        bar_slot,
                        bar.h - 6.0 * scale,
                    )
                }
            })
            .collect();

        let mut tree = TaffyTree::<()>::new();
        let mut cards = Vec::with_capacity(document.cards.len());
        let mut children = Vec::with_capacity(document.cards.len());
        for (index, card) in document.cards.iter().enumerate() {
            let card_width = if dashboard_pair.is_some_and(|pair| pair.contains(&index)) {
                (column - gap) * 0.5
            } else {
                column
            };
            if card.tone == Tone::Chart {
                let node = tree
                    .new_leaf(Style {
                        size: Size {
                            width: length(card_width),
                            height: length(document.traffic_layout.height(card_width, scale)),
                        },
                        ..Style::default()
                    })
                    .map_err(|error| error.to_string())?;
                children.push(node);
                cards.push((node, None, Vec::new(), None, Vec::new()));
                continue;
            }
            let pad = if card.tone == Tone::Primary {
                20.0 * scale
            } else {
                16.0 * scale
            };
            let available = (card_width - 2.0 * pad).max(1.0);
            let mut rows = Vec::new();
            let mut row = |value: &str, size: f32, bold: bool, lines: u8| {
                let style = TextStyle {
                    size: size * scale,
                    bold,
                    lines,
                    center: false,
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
                Some(row(&card.title, 21.0, true, 3)?)
            };
            rows.extend(title);
            let lines: Vec<_> = card
                .lines
                .iter()
                .map(|line| row(line, 14.0, false, 6))
                .collect::<Result<_, _>>()?;
            rows.extend(&lines);

            let mut buttons = Vec::with_capacity(card.buttons.len());
            for button in &card.buttons {
                let [width, _] =
                    text.measure(&button.label, available, TextStyle::new(14.0 * scale, true));
                buttons.push(
                    tree.new_leaf(Style {
                        size: Size {
                            width: length((width + 30.0 * scale).max(56.0 * scale).min(available)),
                            height: length(42.0 * scale),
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
                                width: length(8.0 * scale),
                                height: length(7.0 * scale),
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
        let dashboard_row = if let Some([engine, traffic]) = dashboard_pair {
            let row = tree
                .new_with_children(
                    Style {
                        gap: Size {
                            width: length(gap),
                            height: length(0.0),
                        },
                        ..Style::default()
                    },
                    &[children[engine], children[traffic]],
                )
                .map_err(|error| error.to_string())?;
            children[engine] = row;
            children.remove(traffic);
            Some(row)
        } else {
            None
        };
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
                &children,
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
            .enumerate()
            .map(|(index, (node, title, lines, row, buttons))| {
                let mut card = bounds(node)?.offset(content.x, content.y);
                if let Some(parent) = dashboard_row
                    .filter(|_| dashboard_pair.is_some_and(|pair| pair.contains(&index)))
                {
                    let parent = bounds(parent)?;
                    card = card.offset(parent.x, parent.y);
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
                })
            })
            .collect::<Result<Vec<_>, String>>()?;
        let scroll_limit = (bounds(root)?.h - content.h + 12.0 * scale).max(0.0);
        Ok(Self {
            area,
            scale,
            rail,
            bar,
            brand,
            navigation,
            heading,
            heading_actions: [back, refresh],
            content,
            cards,
            scroll_limit,
        })
    }
}
