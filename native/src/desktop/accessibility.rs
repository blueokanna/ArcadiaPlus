use std::collections::HashMap;

use accesskit::{Action, Node, NodeId, Role, TreeId, TreeInfo, TreeUpdate};
use winit::event::WindowEvent;
use winit::window::Window;

use crate::presentation::{Button, Document, Tone};
use crate::renderer::batch::Rect;

use crate::screen::{Layout, ViewPosition};

pub(super) const ROOT: NodeId = NodeId(1);

pub(super) struct Accessibility {
    adapter: accesskit_winit::Adapter,
    targets: HashMap<NodeId, (String, Option<Rect>)>,
    pub dirty: bool,
}

impl Accessibility {
    pub fn new(adapter: accesskit_winit::Adapter) -> Self {
        Self {
            adapter,
            targets: HashMap::new(),
            dirty: true,
        }
    }

    pub fn event(&mut self, window: &Window, event: &WindowEvent) {
        self.adapter.process_event(window, event);
    }
    pub fn target(&self, id: NodeId) -> Option<(String, Option<Rect>)> {
        self.targets.get(&id).cloned()
    }

    pub fn publish(
        &mut self,
        document: &Document,
        layout: &Layout,
        view: ViewPosition,
        focus: Option<&str>,
    ) {
        if !std::mem::take(&mut self.dirty) {
            return;
        }
        let targets = &mut self.targets;
        self.adapter.update_if_active(|| {
            targets.clear();
            let mut root = Node::new(Role::Window);
            root.set_label("ArcadiaPro");
            root.add_action(Action::ScrollUp);
            root.add_action(Action::ScrollDown);
            let navigation_id = NodeId(9);
            let mut navigation = Node::new(Role::TabList);
            root.push_child(navigation_id);
            let mut nodes = Vec::new();
            let mut focus_id = ROOT;
            let mut add = |id: u64,
                           role: Role,
                           bounds: Rect,
                           label: String,
                           action: Option<(&Button, Option<Rect>)>| {
                let id = NodeId(id);
                let mut node = Node::new(role);
                if role == Role::Label {
                    node.set_value(label);
                } else {
                    node.set_label(label);
                }
                node.set_bounds(accesskit::Rect::new(
                    bounds.x.into(),
                    bounds.y.into(),
                    bounds.right().into(),
                    bounds.bottom().into(),
                ));
                if let Some((button, scroll_to)) = action {
                    if role == Role::Tab {
                        node.set_selected(button.selected);
                    }
                    if button.enabled {
                        node.add_action(Action::Click);
                        node.add_action(Action::Focus);
                        targets.insert(id, (button.token.clone(), scroll_to));
                    } else {
                        node.set_disabled();
                    }
                    if focus == Some(button.token.as_str()) {
                        focus_id = id;
                    }
                }
                if role == Role::Tab {
                    navigation.push_child(id);
                } else {
                    root.push_child(id);
                }
                nodes.push((id, node));
            };
            for (index, (button, &bounds)) in
                document.nav.iter().zip(&layout.navigation).enumerate()
            {
                add(
                    10 + index as u64,
                    Role::Tab,
                    bounds,
                    button.label.clone(),
                    Some((button, None)),
                );
            }
            let heading = layout.heading_text(document);
            add(
                2,
                Role::Heading,
                view.chrome(layout.heading),
                heading.into(),
                None,
            );
            for (index, (button, bounds)) in layout.heading_actions(document).enumerate() {
                add(
                    3 + index as u64,
                    Role::Button,
                    view.chrome(bounds),
                    button.label.clone(),
                    Some((button, None)),
                );
            }
            for (index, (card, geometry)) in document.cards.iter().zip(&layout.cards).enumerate() {
                let base = (index as u64 + 1) << 32;
                let Some(bounds) = layout.visible_card(view, geometry.bounds) else {
                    continue;
                };
                let label = card.accessible_label();
                if !label.is_empty() {
                    add(
                        base,
                        if card.tone == Tone::Chart {
                            Role::Image
                        } else {
                            Role::Label
                        },
                        bounds,
                        label,
                        None,
                    );
                }
                for (index, (button, &original)) in
                    card.buttons.iter().zip(&geometry.buttons).enumerate()
                {
                    if let Some(bounds) = layout.visible_card(view, original) {
                        add(
                            base + index as u64 + 1,
                            Role::Button,
                            bounds,
                            button.label.clone(),
                            Some((button, Some(original))),
                        );
                    }
                }
            }
            for (index, (button, bounds)) in layout.footer_actions(document).enumerate() {
                add(
                    32 + index as u64,
                    Role::Button,
                    view.chrome(bounds),
                    button.label.clone(),
                    Some((button, None)),
                );
            }
            nodes.push((navigation_id, navigation));
            nodes.push((ROOT, root));
            TreeUpdate {
                nodes,
                tree: Some(TreeInfo::new(ROOT)),
                tree_id: TreeId::ROOT,
                focus: focus_id,
            }
        });
    }
}
