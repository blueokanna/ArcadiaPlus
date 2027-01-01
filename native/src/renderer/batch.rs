use std::collections::HashMap;

use bytemuck::{Pod, Zeroable};
use cosmic_text::CacheKey;

pub const MAX_SHAPES: usize = 24_576;
pub const MAX_GLYPH_PIXELS: usize = 1_048_576;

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

impl Primitive {
    pub fn bounds(&self) -> Rect {
        Rect::new(self.rect[0], self.rect[1], self.rect[2], self.rect[3])
    }
}

#[derive(Clone, Copy)]
pub struct Glyph {
    pub index: u32,
    pub color: bool,
}

#[derive(Default)]
pub struct Batch {
    pub shapes: Vec<Primitive>,
    pub pixels: Vec<u32>,
    pub glyphs: HashMap<CacheKey, Glyph>,
}

impl Batch {
    pub fn clear(&mut self) {
        self.shapes.clear();
        self.pixels.clear();
        self.glyphs.clear();
    }

    /// Return the smallest contiguous range used by the dirty region's glyphs.
    /// The filtered primitives are a separate copy with indices relative to this range.
    pub fn damage_pixels(&self, shapes: &mut [Primitive]) -> Option<&[u32]> {
        let mut first = self.pixels.len();
        let mut last = 0;
        for glyph in shapes.iter().filter(|shape| shape.data[0] == 2) {
            let start = glyph.data[1] as usize;
            let count = (glyph.data[2] as usize).checked_mul(glyph.rect[3] as usize)?;
            first = first.min(start);
            last = last.max(start.checked_add(count)?);
        }
        if last == 0 {
            return Some(&[]);
        }
        let pixels = self.pixels.get(first..last)?;
        for glyph in shapes.iter_mut().filter(|shape| shape.data[0] == 2) {
            glyph.data[1] -= first as u32;
        }
        Some(pixels)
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
        if self.shapes.len() < MAX_SHAPES
            && let Some(clip) = rect.intersection(clip)
        {
            self.shapes.push(Primitive {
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

    pub fn rosette(&mut self, rect: Rect, angle: f32, color: [f32; 4], clip: Rect) {
        self.push(rect, [angle, 0.0, 0.0, 0.0], color, color, [4, 0, 0, 0], clip);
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
}
