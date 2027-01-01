use std::collections::HashMap;

use cosmic_text::{
    Align, Attrs, Buffer, CacheKey, Ellipsize, EllipsizeHeightLimit, Family, FontSystem, Metrics,
    Shaping, SwashCache, SwashContent, Weight, Wrap,
};

use super::batch::{Batch, Glyph, Rect, coverage_words};

#[derive(Clone, Copy, Hash, Eq, PartialEq)]
struct LayoutStyle {
    size: u16,
    width: u16,
    lines: u8,
    weight: Weight,
    center: bool,
}

struct Layout {
    glyphs: Vec<(CacheKey, i32, i32)>,
    height: f32,
    width: f32,
    last_used: u64,
}

const LAYOUT_BYTES: usize = 768 * 1024;
const LAYOUT_ENTRIES: usize = 768;

type Layouts = HashMap<LayoutStyle, HashMap<Box<str>, Layout>>;

#[derive(Clone, Copy)]
pub struct TextStyle {
    pub size: f32,
    pub lines: u8,
    pub weight: Weight,
    pub center: bool,
}

impl TextStyle {
    pub fn new(size: f32, bold: bool) -> Self {
        Self {
            size,
            weight: if bold { Weight::BOLD } else { Weight::NORMAL },
            lines: 1,
            center: false,
        }
    }

    pub fn label(scale: f32) -> Self {
        Self {
            weight: Weight::MEDIUM,
            ..Self::new(14.0 * scale, false)
        }
    }

    fn layout_style(self, width: f32) -> LayoutStyle {
        LayoutStyle {
            size: (self.size.clamp(6.0, 192.0) * 4.0).round() as u16,
            width: width.clamp(1.0, f32::from(u16::MAX)) as u16,
            lines: self.lines.max(1),
            weight: self.weight,
            center: self.center,
        }
    }
}

pub struct Text {
    fonts: FontSystem,
    raster: SwashCache,
    platform_fonts_loaded: bool,
    layouts: Layouts,
    layout_bytes: usize,
    layout_entries: usize,
    use_count: u64,
}

impl Text {
    pub fn new() -> Self {
        use cosmic_text::fontdb::{Database, Source};
        use std::sync::Arc;

        let mut db = Database::new();
        for bytes in [
            include_bytes!("../../../assets/fonts/GoogleSansFlex.ttf").as_slice(),
            include_bytes!("../../../assets/fonts/HarmonyOS_Sans_SC_Regular.ttf").as_slice(),
        ] {
            db.load_font_source(Source::Binary(Arc::new(bytes)));
        }
        db.set_sans_serif_family("Google Sans Flex");
        Self {
            fonts: FontSystem::new_with_locale_and_db("zh-CN".into(), db),
            raster: SwashCache::new(),
            platform_fonts_loaded: false,
            layouts: HashMap::new(),
            layout_bytes: 0,
            layout_entries: 0,
            use_count: 0,
        }
    }

    fn layout(
        &mut self,
        value: &str,
        width: f32,
        style: TextStyle,
    ) -> (&Layout, &mut FontSystem, &mut SwashCache) {
        if self.layout_bytes >= LAYOUT_BYTES || self.layout_entries >= LAYOUT_ENTRIES {
            let mut uses = Vec::with_capacity(self.layout_entries);
            uses.extend(
                self.layouts
                    .values()
                    .flat_map(|group| group.values().map(|layout| layout.last_used)),
            );
            let middle = uses.len() / 2;
            let (_, keep_after, _) = uses.select_nth_unstable(middle);
            self.layouts.retain(|_, group| {
                group.retain(|value, layout| {
                    if layout.last_used >= *keep_after {
                        return true;
                    }
                    self.layout_bytes -= layout.bytes(value);
                    self.layout_entries -= 1;
                    false
                });
                !group.is_empty()
            });
        }
        let value = if value.len() > 768 {
            value
                .char_indices()
                .nth(768)
                .map_or(value, |(index, _)| &value[..index])
        } else {
            value
        };
        self.use_count += 1;
        let style = style.layout_style(width);
        let group = self.layouts.entry(style).or_default();
        if !group.contains_key(value) {
            let size = f32::from(style.size) / 4.0;
            let line_height = (size
                * if style.weight == Weight::MEDIUM {
                    20.0 / 14.0
                } else {
                    1.32
                })
            .ceil();
            let mut buffer = Buffer::new_empty(Metrics::new(size, line_height));
            buffer.set_size(
                Some(f32::from(style.width)),
                Some(line_height * f32::from(style.lines)),
            );
            buffer.set_wrap(if style.lines == 1 {
                Wrap::None
            } else {
                Wrap::WordOrGlyph
            });
            buffer.set_ellipsize(Ellipsize::End(EllipsizeHeightLimit::Lines(usize::from(
                style.lines,
            ))));
            let attrs = Attrs::new().family(Family::SansSerif).weight(style.weight);
            let align = style.center.then_some(Align::Center);
            let shape = |buffer: &mut Buffer, fonts: &mut FontSystem| {
                buffer.set_text(value, &attrs, Shaping::Advanced, align);
                buffer.shape_until_scroll(fonts, false);
            };
            shape(&mut buffer, &mut self.fonts);
            if !self.platform_fonts_loaded
                && buffer
                    .layout_runs()
                    .any(|run| run.glyphs.iter().any(|glyph| glyph.glyph_id == 0))
            {
                self.platform_fonts_loaded = true;
                load_platform_fonts(self.fonts.db_mut());
                shape(&mut buffer, &mut self.fonts);
            }
            let mut layout = Layout {
                glyphs: Vec::new(),
                height: line_height,
                width: 0.0,
                last_used: self.use_count,
            };
            for run in buffer.layout_runs().take(usize::from(style.lines)) {
                layout.height = run.line_top + run.line_height;
                layout.width = layout.width.max(run.line_w);
                layout.glyphs.extend(run.glyphs.iter().map(|glyph| {
                    let physical = glyph.physical((0.0, run.line_y), 1.0);
                    (physical.cache_key, physical.x, physical.y)
                }));
            }
            self.layout_bytes += layout.bytes(value);
            self.layout_entries += 1;
            group.insert(value.into(), layout);
        }
        let layout = group
            .get_mut(value)
            .expect("text was shaped for this style");
        layout.last_used = self.use_count;
        (layout, &mut self.fonts, &mut self.raster)
    }

    pub fn measure(&mut self, value: &str, width: f32, style: TextStyle) -> [f32; 2] {
        let (layout, _, _) = self.layout(value, width, style);
        [layout.width.min(width), layout.height]
    }

    pub fn draw(
        &mut self,
        batch: &mut Batch,
        value: &str,
        rect: Rect,
        style: TextStyle,
        color: [f32; 4],
        clip: Rect,
    ) {
        let Some(clip) = batch.clip(rect, clip) else {
            return;
        };
        let (layout, fonts, raster) = self.layout(value, rect.w, style);
        for &(cache_key, x, y) in &layout.glyphs {
            let x = rect.x.round() + x as f32;
            let y = rect.y.round() + y as f32;
            if let Some(&glyph) = batch.atlas.glyphs.get(&cache_key) {
                batch.glyph(glyph.bounds.offset(x, y), glyph, color, clip);
                continue;
            }
            if !batch.admit_glyph() {
                continue;
            }
            let Some(image) = raster.get_image_uncached(fonts, cache_key) else {
                batch.atlas.glyphs.insert(
                    cache_key,
                    Glyph {
                        index: 0,
                        color: false,
                        bounds: Rect::default(),
                    },
                );
                continue;
            };
            let bounds = Rect::new(
                image.placement.left as f32,
                -(image.placement.top as f32),
                image.placement.width as f32,
                image.placement.height as f32,
            );
            let positioned = bounds.offset(x, y);
            if positioned.intersection(clip).is_none() {
                continue;
            }
            let count = image.placement.width as usize * image.placement.height as usize;
            let color_glyph = image.content == SwashContent::Color;
            let words = if color_glyph {
                count
            } else {
                count.div_ceil(4)
            };
            if !batch.admit_pixels(words) {
                continue;
            }
            let glyph = Glyph {
                index: batch.atlas.words.len() as u32,
                color: color_glyph,
                bounds,
            };
            match image.content {
                SwashContent::Color if image.data.len() == count * 4 => {
                    batch.atlas.words.extend(
                        image
                            .data
                            .chunks_exact(4)
                            .map(|rgba| u32::from_le_bytes([rgba[0], rgba[1], rgba[2], rgba[3]])),
                    );
                }
                SwashContent::Mask if image.data.len() == count => {
                    batch.atlas.words.extend(coverage_words(&image.data));
                }
                SwashContent::SubpixelMask if image.data.len() == count * 4 => {
                    batch
                        .atlas
                        .words
                        .extend(image.data.chunks(16).map(|pixels| {
                            let mut coverage = [0; 4];
                            for (sample, rgb) in coverage.iter_mut().zip(pixels.chunks_exact(4)) {
                                *sample = rgb[0].max(rgb[1]).max(rgb[2]);
                            }
                            u32::from_le_bytes(coverage)
                        }));
                }
                _ => continue,
            }
            batch.atlas.glyphs.insert(cache_key, glyph);
            batch.glyph(positioned, glyph, color, clip);
        }
    }
}

fn load_platform_fonts(db: &mut cosmic_text::fontdb::Database) {
    #[cfg(feature = "desktop")]
    db.load_system_fonts();
    #[cfg(any(target_os = "android", target_env = "ohos"))]
    db.load_fonts_dir("/system/fonts");
    #[cfg(target_os = "ios")]
    for path in [
        "/System/Library/Fonts/Core/AppleColorEmoji@2x.ttc",
        "/System/Library/Fonts/Core/AppleColorEmoji.ttc",
    ] {
        let _ = db.load_font_file(path);
    }
}

impl Layout {
    fn bytes(&self, value: &str) -> usize {
        size_of::<Self>() + value.len() + self.glyphs.capacity() * size_of::<(CacheKey, i32, i32)>()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::renderer::batch::Atlas;

    #[test]
    fn scrolling_repositions_text_without_rebuilding_the_glyph_atlas() {
        let mut text = Text::new();
        let mut atlas = Atlas::default();
        let mut shapes = Vec::new();
        let clip = Rect::new(0.0, 0.0, 320.0, 140.0);
        let label = Rect::new(5.0, 56.0, 250.0, 36.0);
        let style = TextStyle::new(20.0, true);
        let color = [1.0; 4];

        text.draw(
            &mut Batch::new(&mut atlas, &mut shapes, clip),
            "Traffic 流量",
            label,
            style,
            color,
            clip,
        );
        let pixels = atlas.words.len();
        let before = shapes[0].bounds();
        assert!(pixels > 0);

        text.draw(
            &mut Batch::new(&mut atlas, &mut shapes, clip),
            "Traffic 流量",
            label.offset(0.0, -32.0),
            style,
            color,
            clip,
        );
        assert_eq!(atlas.words.len(), pixels);
        assert_eq!(shapes[0].bounds(), before.offset(0.0, -32.0));

        text.draw(
            &mut Batch::new(&mut atlas, &mut shapes, clip),
            "Traffic 流量",
            label.offset(0.0, -100.0),
            style,
            color,
            clip,
        );
        assert!(shapes.is_empty());
    }
}
