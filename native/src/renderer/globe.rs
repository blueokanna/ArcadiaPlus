use super::batch::{Batch, Rect, rgba};
use crate::appearance::Colors;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Coordinates {
    latitude: f32,
    longitude: f32,
}

impl Coordinates {
    pub fn new(latitude: f32, longitude: f32) -> Option<Self> {
        ((-90.0..=90.0).contains(&latitude) && (-180.0..=180.0).contains(&longitude)).then_some(
            Self {
                latitude,
                longitude,
            },
        )
    }
}

pub fn draw(
    batch: &mut Batch,
    tile: Rect,
    scale: f32,
    colors: Colors,
    coordinates: Option<Coordinates>,
    clip: Rect,
) {
    let Some(clip) = tile.intersection(clip) else {
        return;
    };
    let radius = 0.45 * tile.w.min(tile.h);
    let center = [
        tile.right() - tile.w.min(tile.h) * 0.5,
        tile.y + tile.h * 0.5,
    ];
    let circle = |[x, y]: [f32; 2], r: f32| Rect::new(x - r, y - r, r * 2.0, r * 2.0);
    let latitude = coordinates.map_or(20.0, |point| point.latitude);
    let longitude = coordinates.map_or(5.0, |point| point.longitude);
    let (sin_lat, cos_lat) = (latitude.clamp(-66.0, 66.0) + 9.0).to_radians().sin_cos();
    let camera_lon = (longitude - 20.0).to_radians();
    batch.outline(
        circle(center, radius + 2.5 * scale),
        radius + 2.5 * scale,
        scale,
        rgba(colors.outline, 0.9),
        clip,
    );
    batch.globe(
        circle(center, radius),
        [sin_lat, cos_lat, camera_lon, radius],
        [rgba(colors.primary_container, 1.0), rgba(colors.high, 1.0)],
        colors.muted,
        clip,
    );

    if let Some(point) = coordinates {
        let (sin, cos) = point.latitude.to_radians().sin_cos();
        let (sin_delta, cos_delta) = (point.longitude.to_radians() - camera_lon).sin_cos();
        let depth = sin_lat * sin + cos_lat * cos * cos_delta;
        if depth > 0.0 {
            let marker = [
                center[0] + radius * cos * sin_delta,
                center[1] + radius * (sin_lat * cos * cos_delta - cos_lat * sin),
            ];
            let dot = (radius * 0.052).max(2.8 * scale);
            batch.rounded(
                circle(marker, dot * 2.8),
                dot * 2.8,
                rgba(colors.primary, 0.24),
                clip,
            );
            batch.rounded(
                circle(marker, dot * 1.5),
                dot * 1.5,
                rgba(colors.surface, 1.0),
                clip,
            );
            batch.rounded(circle(marker, dot), dot, rgba(colors.primary, 1.0), clip);
        }
    }
}

// Natural Earth 5.1.2, 1:110m land (public domain). These are the original
// ArcadiaPlus globe cells, packed by latitude from south to north. A row
// contains up to 120 cells, with fewer cells toward the poles.
pub(super) const LAND: [u32; 240] = [
    0x00000007, 0x00000000, 0x00000000, 0x00000000, 0x000001ff, 0x00000000, 0x00000000, 0x00000000,
    0x00007fde, 0x00000000, 0x00000000, 0x00000000, 0x001ffe3c, 0x00000000, 0x00000000, 0x00000000,
    0x07fff1f8, 0x00000000, 0x00000000, 0x00000000, 0xffff87a0, 0x00000001, 0x00000000, 0x00000000,
    0xffa01000, 0x0000003f, 0x00000000, 0x00000000, 0x60004000, 0x000003fe, 0x00000000, 0x00000000,
    0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000,
    0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000,
    0x00200000, 0x00000000, 0x00000000, 0x00000000, 0x00800000, 0x00000000, 0x00000000, 0x00000000,
    0x03000000, 0x00000000, 0x00010000, 0x00000000, 0x0c000000, 0x00000000, 0x00000000, 0x00000000,
    0x38000000, 0x00000000, 0x00000000, 0x00000000, 0xf0000000, 0x00000000, 0x00700000, 0x00000000,
    0xc0000000, 0x00000005, 0x07020000, 0x00000000, 0x80000000, 0x0700000f, 0x3ff00000, 0x00000000,
    0x00000000, 0x3e00003f, 0xffc00000, 0x00000001, 0x00000000, 0xfc0000fe, 0xff000000, 0x0000000f,
    0x00000000, 0xf00007fc, 0xf8000023, 0x0000003f, 0x00000000, 0xe0000ffc, 0x800000cf, 0x0000007f,
    0x00000000, 0xe0001ffc, 0x0000013f, 0x000000be, 0x00000000, 0x80003ffc, 0x000004ff, 0x00000060,
    0x00000000, 0x80007ffe, 0x000000ff, 0x00000000, 0x00000000, 0x0000fffe, 0x800000ff, 0x00000e01,
    0x00000000, 0x00007ffe, 0x400001ff, 0x00000e00, 0x00000000, 0x80001ffe, 0x400003ff, 0x00000116,
    0x00000000, 0x800007fc, 0x600007ff, 0x00000007, 0x00000000, 0xc20007fc, 0x10000fff, 0x0000000c,
    0x00000000, 0xff8000fc, 0x10400fff, 0x00000000, 0x80000000, 0xffc0005c, 0x28100dff, 0x00000008,
    0x60000000, 0xffe00000, 0x3c1802ff, 0x00000004, 0x1c000000, 0xfff00000, 0x0e0e03bf, 0x00000001,
    0x13800000, 0xfff80004, 0x03c787ef, 0x00000000, 0x41800000, 0xfffc0000, 0x07f7e3f7, 0x00000000,
    0x01f00000, 0xfffc0000, 0x03ffff1e, 0x00000000, 0x10f00000, 0xfffe0000, 0x00ffffff, 0x00000000,
    0x0ff80000, 0xe67f0000, 0x003fffff, 0x00000000, 0x0fff0000, 0xf80f0000, 0x0013ffff, 0x00000000,
    0x0fff8000, 0xdfa86000, 0x0012ffff, 0x00000000, 0x07ffc000, 0xfbee3800, 0x00003fff, 0x00000000,
    0x07ffe000, 0xff63da00, 0x00004fff, 0x00000000, 0x0fffe000, 0xffdffe00, 0x000005ff, 0x00000000,
    0x04fff000, 0xffffff80, 0x0000001f, 0x00000000, 0x01effc00, 0xfffffff0, 0x00000013, 0x00000000,
    0x007bfe08, 0x8fffffd2, 0x00000001, 0x00000000, 0x001c7f90, 0x08fffff2, 0x00000000, 0x00000000,
    0x60213ffc, 0x00dfffff, 0x00000000, 0x00000000, 0xf08d9ffc, 0x000fffff, 0x00000000, 0x00000000,
    0xee075ffd, 0x00003ffe, 0x00000000, 0x00000000, 0xf801cf84, 0x0000003f, 0x00000000, 0x00000000,
    0x4e0072a0, 0x00000000, 0x00000000, 0x00000000, 0x00400ea0, 0x00000000, 0x00000000, 0x00000000,
    0x000013a0, 0x00000000, 0x00000000, 0x00000000, 0x00000050, 0x00000000, 0x00000000, 0x00000000,
    0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000,
];
