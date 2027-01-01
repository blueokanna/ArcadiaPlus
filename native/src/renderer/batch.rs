use std::collections::HashMap;

use bytemuck::{Pod, Zeroable};
use cosmic_text::CacheKey;

use crate::appearance::NavigationMaterial;

pub const MAX_SHAPES: usize = 24_576;
// One word holds four mask pixels or one RGBA pixel.
pub const MAX_ATLAS_WORDS: usize = 1_048_576;
const MAX_CACHED_GLYPHS: usize = 8192;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

impl Rect {
    pub const fn new(x: f32, y: f32, w: f32, h: f32) -> Self {
        Self { x, y, w, h }
    }

    pub fn padded(self, padding: f32) -> Self {
        Self::new(
            self.x - padding,
            self.y - padding,
            self.w + 2.0 * padding,
            self.h + 2.0 * padding,
        )
    }

    pub fn offset(self, x: f32, y: f32) -> Self {
        Self::new(self.x + x, self.y + y, self.w, self.h)
    }
    pub fn right(self) -> f32 {
        self.x + self.w
    }
    pub fn bottom(self) -> f32 {
        self.y + self.h
    }

    pub fn intersection(self, other: Self) -> Option<Self> {
        let x = self.x.max(other.x);
        let y = self.y.max(other.y);
        let w = self.right().min(other.right()) - x;
        let h = self.bottom().min(other.bottom()) - y;
        (w > 0.0 && h > 0.0).then(|| Self::new(x, y, w, h))
    }

    pub fn union(self, other: Self) -> Self {
        let x = self.x.min(other.x);
        let y = self.y.min(other.y);
        Self::new(
            x,
            y,
            self.right().max(other.right()) - x,
            self.bottom().max(other.bottom()) - y,
        )
    }

    pub fn contains(self, point: [f32; 2]) -> bool {
        self.x <= point[0]
            && point[0] < self.right()
            && self.y <= point[1]
            && point[1] < self.bottom()
    }
}

pub fn rgba(hex: u32, alpha: f32) -> [f32; 4] {
    [
        ((hex >> 16) & 255) as f32 / 255.0,
        ((hex >> 8) & 255) as f32 / 255.0,
        (hex & 255) as f32 / 255.0,
        alpha,
    ]
}

pub fn attachment_color(mut rgba: [f32; 4], srgb: bool) -> [f32; 4] {
    if srgb {
        for channel in &mut rgba[..3] {
            *channel = if *channel <= 0.04045 {
                *channel / 12.92
            } else {
                ((*channel + 0.055) / 1.055).powf(2.4)
            };
        }
    }
    rgba
}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
pub struct Primitive {
    rect: [f32; 4],
    geometry: [f32; 4],
    fill: [f32; 4],
    accent: [f32; 4],
    clip: [f32; 4],
    data: [u32; 4],
}

#[cfg(test)]
impl Primitive {
    #[cfg(test)]
    pub fn bounds(&self) -> Rect {
        Rect::new(self.rect[0], self.rect[1], self.rect[2], self.rect[3])
    }
}

#[derive(Clone, Copy)]
pub struct Glyph {
    pub index: u32,
    pub color: bool,
    pub bounds: Rect,
}

#[derive(Default)]
pub struct Atlas {
    pub words: Vec<u32>,
    pub glyphs: HashMap<CacheKey, Glyph>,
    pub generation: u64,
    symbols: HashMap<(usize, usize), u32>,
    land: Option<u32>,
}

pub trait Primitives {
    fn clear(&mut self);
    fn push(&mut self, primitive: Primitive);
}

pub fn coverage_words(bytes: &[u8]) -> impl Iterator<Item = u32> {
    bytes.chunks(4).map(|coverage| {
        let mut word = [0; 4];
        word[..coverage.len()].copy_from_slice(coverage);
        u32::from_le_bytes(word)
    })
}

#[cfg(any(test, feature = "experimental-opengl"))]
impl Primitives for Vec<Primitive> {
    fn clear(&mut self) {
        Vec::clear(self);
    }

    fn push(&mut self, primitive: Primitive) {
        if self.len() < MAX_SHAPES {
            Vec::push(self, primitive);
        }
    }
}

pub struct Batch<'a> {
    pub atlas: &'a mut Atlas,
    output: &'a mut dyn Primitives,
    damage: Rect,
    has_old_pixels: bool,
    atlas_full: bool,
}

impl<'a> Batch<'a> {
    pub fn new(atlas: &'a mut Atlas, output: &'a mut dyn Primitives, damage: Rect) -> Self {
        output.clear();
        Self {
            has_old_pixels: !atlas.words.is_empty() || !atlas.glyphs.is_empty(),
            atlas,
            output,
            damage,
            atlas_full: false,
        }
    }

    pub fn clip(&self, rect: Rect, clip: Rect) -> Option<Rect> {
        rect.intersection(clip)?.intersection(self.damage)
    }

    pub fn admit_pixels(&mut self, count: usize) -> bool {
        let fits = count <= MAX_ATLAS_WORDS.saturating_sub(self.atlas.words.len());
        self.atlas_full |= !fits;
        fits
    }

    pub fn admit_glyph(&mut self) -> bool {
        let fits = self.atlas.glyphs.len() < MAX_CACHED_GLYPHS;
        self.atlas_full |= !fits;
        fits
    }

    /// Primitives hold atlas indices, so a reset also restarts scene emission.
    pub fn recycle_atlas(&mut self) -> bool {
        if !(self.atlas_full && self.has_old_pixels) {
            return false;
        }
        self.atlas.words.clear();
        self.atlas.glyphs.clear();
        self.atlas.symbols.clear();
        self.atlas.land = None;
        self.atlas.generation = self.atlas.generation.wrapping_add(1);
        self.output.clear();
        self.has_old_pixels = false;
        self.atlas_full = false;
        true
    }

    fn push(
        &mut self,
        rect: Rect,
        geometry: [f32; 4],
        fill: [f32; 4],
        accent: [f32; 4],
        data: [u32; 4],
        clip: Rect,
    ) {
        if let Some(clip) = self.clip(rect, clip) {
            self.output.push(Primitive {
                rect: [rect.x, rect.y, rect.w, rect.h],
                geometry,
                fill,
                accent,
                clip: [clip.x, clip.y, clip.right(), clip.bottom()],
                data,
            });
        }
    }

    pub fn rounded(&mut self, rect: Rect, radius: f32, color: [f32; 4], clip: Rect) {
        self.rounded_gradient(rect, radius, color, color, 0.0, clip);
    }

    pub fn outline(&mut self, rect: Rect, radius: f32, width: f32, color: [f32; 4], clip: Rect) {
        self.push(
            rect.padded(1.0),
            [radius.min(rect.w.min(rect.h) * 0.5), 1.0, width, 0.0],
            color,
            color,
            [7, 0, 0, 0],
            clip,
        );
    }

    pub fn rosette(&mut self, rect: Rect, angle: f32, color: [f32; 4], clip: Rect) {
        self.push(
            rect,
            [angle, 0.0, 0.0, 0.0],
            color,
            color,
            [4, 0, 0, 0],
            clip,
        );
    }

    pub fn rounded_gradient(
        &mut self,
        rect: Rect,
        radius: f32,
        fill: [f32; 4],
        accent: [f32; 4],
        blur: f32,
        clip: Rect,
    ) {
        if rect.w <= 0.0 || rect.h <= 0.0 {
            return;
        }
        let radius = radius.min(rect.w.min(rect.h) * 0.5);
        self.push(
            rect.padded(1.0),
            [radius, 1.0, blur, 0.0],
            fill,
            accent,
            [if blur == 0.0 { 0 } else { 3 }, 0, 0, 0],
            clip,
        );
    }

    pub fn navigation_surface(
        &mut self,
        rect: Rect,
        radius: f32,
        [fill, accent]: [[f32; 4]; 2],
        scale: f32,
        material: NavigationMaterial,
        clip: Rect,
    ) {
        let (blur, finish, opacity) = match material {
            NavigationMaterial::LiquidGlass => (13.0, 0.0, fill[3]),
            NavigationMaterial::AeroGlass => (9.0, 1.0, 0.88),
            NavigationMaterial::GaussianBlur => (22.0, 2.0, 0.87),
            NavigationMaterial::Material | NavigationMaterial::Solid => {
                self.rounded(rect, radius, [fill[0], fill[1], fill[2], 1.0], clip);
                return;
            }
        };
        self.push(
            rect.padded(1.0),
            [
                radius.min(rect.w.min(rect.h) * 0.5),
                1.0,
                blur * scale,
                finish,
            ],
            [fill[0], fill[1], fill[2], opacity],
            accent,
            [3, 0, 0, 0],
            clip,
        );
    }

    pub fn line(&mut self, a: [f32; 2], b: [f32; 2], width: f32, color: [f32; 4], clip: Rect) {
        let radius = width * 0.5;
        self.push(
            Rect::new(
                a[0].min(b[0]),
                a[1].min(b[1]),
                (a[0] - b[0]).abs(),
                (a[1] - b[1]).abs(),
            )
            .padded(radius + 1.0),
            [a[0], a[1], b[0], b[1]],
            color,
            [radius, 0.0, 0.0, 0.0],
            [1, 0, 0, 0],
            clip,
        );
    }

    pub fn glyph(&mut self, rect: Rect, glyph: Glyph, color: [f32; 4], clip: Rect) {
        self.push(
            rect,
            [0.0; 4],
            color,
            [0.0; 4],
            [2, glyph.index, rect.w as u32, u32::from(glyph.color)],
            clip,
        );
    }

    pub fn globe(
        &mut self,
        rect: Rect,
        view: [f32; 4],
        [highlight, ocean]: [[f32; 4]; 2],
        land: u32,
        clip: Rect,
    ) {
        let map = &super::globe::LAND;
        if self.clip(rect, clip).is_none() {
            return;
        }
        let offset = if let Some(offset) = self.atlas.land {
            offset
        } else if self.admit_pixels(map.len()) {
            let offset = self.atlas.words.len() as u32;
            self.atlas.words.extend_from_slice(map);
            self.atlas.land = Some(offset);
            offset
        } else {
            return;
        };
        self.push(
            rect.padded(1.0),
            view,
            highlight,
            ocean,
            [6, offset, land, 0],
            clip,
        );
    }

    pub fn symbol(&mut self, rect: Rect, pixels: &'static [u8], tint: Option<u32>, clip: Rect) {
        if self.clip(rect, clip).is_none() {
            return;
        }
        let side = if pixels.len() == 32 * 32 * 4 { 32 } else { 64 };
        debug_assert_eq!(pixels.len(), side * side * 4);
        let Some(offset) = self.symbol_words(pixels) else {
            return;
        };
        self.push(
            rect,
            [0.0; 4],
            rgba(tint.unwrap_or(0xffffff), 1.0),
            [0.0; 4],
            [5, offset, side as u32, u32::from(tint.is_some())],
            clip,
        );
    }

    pub fn icon(
        &mut self,
        rect: Rect,
        mask: &'static [u8],
        side: usize,
        color: [f32; 4],
        clip: Rect,
    ) {
        debug_assert_eq!(mask.len(), side * side);
        if self.clip(rect, clip).is_some()
            && let Some(offset) = self.symbol_words(mask)
        {
            self.push(
                rect,
                [0.0; 4],
                color,
                [0.0; 4],
                [8, offset, side as u32, 1],
                clip,
            );
        }
    }

    fn symbol_words(&mut self, pixels: &'static [u8]) -> Option<u32> {
        let key = (pixels.as_ptr() as usize, pixels.len());
        if let Some(&offset) = self.atlas.symbols.get(&key) {
            return Some(offset);
        }
        if !self.admit_pixels(pixels.len().div_ceil(4)) {
            return None;
        }
        let offset = self.atlas.words.len() as u32;
        self.atlas.words.extend(coverage_words(pixels));
        self.atlas.symbols.insert(key, offset);
        Some(offset)
    }
}
