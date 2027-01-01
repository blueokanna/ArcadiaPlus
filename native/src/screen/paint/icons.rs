use crate::model::Page;
use crate::renderer::batch::{Batch, Rect};

#[derive(Clone, Copy)]
#[repr(u8)]
pub(super) enum Icon {
    Home,
    Globe,
    Profile,
    Activity,
    Adjust,
    Shield,
    Add,
    Direct,
    Rules,
    Back,
    Refresh,
    Service,
    Speed,
    Lock,
    Layout,
    Settings,
    Play,
    Stop,
    Link,
    Delete,
    Close,
    Check,
    Tunnel,
    Power,
    Download,
    Copy,
    QrCode,
    QrScanner,
    Brand,
}

impl From<Page> for Icon {
    fn from(page: Page) -> Self {
        match page {
            Page::Overview => Self::Home,
            Page::Proxies => Self::Globe,
            Page::Profiles => Self::Profile,
            Page::Activity | Page::Logs => Self::Activity,
            Page::Rules => Self::Rules,
            Page::Settings | Page::ThemeMode | Page::About | Page::BasicConfiguration => {
                Self::Settings
            }
            Page::NetworkSettings | Page::DnsSettings => Self::Tunnel,
            Page::NavigationAppearance | Page::AdvancedConfiguration | Page::SnifferSettings => {
                Self::Adjust
            }
            Page::ProfileImport => Self::Add,
            Page::DashboardLayout => Self::Layout,
        }
    }
}

const MASK_SIDE: usize = 48;
const MASK_BYTES: usize = MASK_SIDE * MASK_SIDE;
const MASKS: &[u8; Icon::Brand as usize * MASK_BYTES] = include_bytes!("material-icons.a8");

pub(super) fn icon(
    batch: &mut Batch<'_>,
    mark: Icon,
    [cx, cy]: [f32; 2],
    scale: f32,
    color: [f32; 4],
    clip: Rect,
) {
    if matches!(mark, Icon::Brand) {
        let point = |x, y| [cx + x * scale, cy + y * scale];
        for (start, end) in [
            (point(-10.0, 8.0), point(0.0, -9.0)),
            (point(0.0, -9.0), point(10.0, 8.0)),
            (point(-5.0, 8.0), point(5.0, 8.0)),
        ] {
            batch.line(start, end, 1.75 * scale, color, clip);
        }
        return;
    }
    let offset = mark as usize * MASK_BYTES;
    let size = 24.0 * scale;
    batch.icon(
        Rect::new(cx - size * 0.5, cy - size * 0.5, size, size),
        &MASKS[offset..offset + MASK_BYTES],
        MASK_SIDE,
        color,
        clip,
    );
}
