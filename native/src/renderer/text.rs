use std::collections::HashMap;

use cosmic_text::{
    Align, Attrs, Buffer, CacheKey, Family, FontSystem, Metrics, Shaping, SwashCache, SwashContent,
    Weight, Wrap,
};

use super::batch::{Batch, Glyph, MAX_GLYPH_PIXELS, Rect};

#[derive(Debug, Hash, Eq, PartialEq)]
struct LayoutKey {
    text: String,
    size: u16,
    width: u16,
    lines: u8,
    bold: bool,
    center: bool,
}

struct Layout {
    glyphs: Vec<(CacheKey, i32, i32)>,
    height: f32,
    width: f32,
}

#[derive(Clone, Copy)]
pub struct TextStyle {
    pub size: f32,
    pub lines: u8,
    pub bold: bool,
    pub center: bool,
}

impl TextStyle {
    pub fn new(size: f32, bold: bool) -> Self {
        Self {
            size,
            bold,
            lines: 1,
            center: false,
        }
    }

    fn key(self, value: &str, width: f32) -> LayoutKey {
        let truncated = value
            .char_indices()
            .nth(768)
            .map_or(value, |(index, _)| &value[..index]);
        LayoutKey {
            text: truncated.to_owned(),
            size: (self.size.clamp(6.0, 192.0) * 4.0).round() as u16,
            width: width.clamp(1.0, f32::from(u16::MAX)) as u16,
            lines: self.lines.max(1),
            bold: self.bold,
            center: self.center,
        }
    }
}

pub struct Text {
    fonts: FontSystem,
    raster: SwashCache,
    layouts: HashMap<LayoutKey, Layout>,
}

impl Text {
    pub fn new() -> Self {
        use cosmic_text::fontdb::{Database, Source};
        use std::sync::Arc;

        let mut db = Database::new();
        #[cfg(feature = "desktop")]
        db.load_system_fonts();
        for bytes in [
            include_bytes!("../../../assets/fonts/Roboto-Regular.ttf").as_slice(),
            include_bytes!("../../../assets/fonts/Roboto-Bold.ttf").as_slice(),
            include_bytes!("../../../assets/fonts/HarmonyOS_Sans_SC_Regular.ttf").as_slice(),
        ] {
            db.load_font_source(Source::Binary(Arc::new(bytes)));
        }
        #[cfg(any(target_os = "android", target_env = "ohos"))]
        db.load_fonts_dir("/system/fonts");
        #[cfg(target_os = "ios")]
        for path in [
            "/System/Library/Fonts/Core/AppleColorEmoji@2x.ttc",
            "/System/Library/Fonts/Core/AppleColorEmoji.ttc",
        ] {
            let _ = db.load_font_file(path);
        }
        db.set_sans_serif_family("Roboto");
        Self {
            fonts: FontSystem::new_with_locale_and_db("zh-CN".into(), db),
            raster: SwashCache::new(),
            layouts: HashMap::new(),
        }
    }

    fn layout(&mut self, key: LayoutKey) -> &Layout {
        if self.layouts.len() >= 2048 && !self.layouts.contains_key(&key) {
            self.layouts.clear();
        }
        self.layouts.entry(key).or_insert_with_key(|key| {
            let size = f32::from(key.size) / 4.0;
            let line_height = (size * 1.32).ceil();
            let mut buffer = Buffer::new_empty(Metrics::new(size, line_height));
            buffer.set_size(
                Some(f32::from(key.width)),
                Some(line_height * f32::from(key.lines)),
            );
            buffer.set_wrap(if key.lines == 1 {
                Wrap::None
            } else {
                Wrap::WordOrGlyph
            });
            let attrs = Attrs::new().family(Family::SansSerif).weight(if key.bold {
                Weight::BOLD
            } else {
                Weight::NORMAL
            });
            buffer.set_text(
                &key.text,
                &attrs,
                Shaping::Advanced,
                key.center.then_some(Align::Center),
            );
            buffer.shape_until_scroll(&mut self.fonts, false);
            let mut layout = Layout {
                glyphs: Vec::new(),
                height: line_height,
                width: 0.0,
            };
            for run in buffer.layout_runs().take(usize::from(key.lines)) {
                layout.height = run.line_top + run.line_height;
                layout.width = layout.width.max(run.line_w);
                layout.glyphs.extend(run.glyphs.iter().map(|glyph| {
                    let physical = glyph.physical((0.0, run.line_y), 1.0);
                    (physical.cache_key, physical.x, physical.y)
                }));
            }
            layout
        })
    }

    pub fn measure(&mut self, value: &str, width: f32, style: TextStyle) -> [f32; 2] {
        let layout = self.layout(style.key(value, width));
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
        let Some(clip) = rect.intersection(clip) else {
            return;
        };
        let key = style.key(value, rect.w);
        self.layout(key);
        let key = style.key(value, rect.w);
        if self.raster.image_cache.len() >= 8192 {
            self.raster.image_cache.clear();
        }
        for &(cache_key, x, y) in &self.layouts[&key].glyphs {
            let Some(image) = self.raster.get_image(&mut self.fonts, cache_key) else {
                continue;
            };
            let bounds = Rect::new(
                rect.x.round() + x as f32 + image.placement.left as f32,
                rect.y.round() + y as f32 - image.placement.top as f32,
                image.placement.width as f32,
                image.placement.height as f32,
            );
            if bounds.intersection(clip).is_none() {
                continue;
            }
            let glyph =
                if let Some(glyph) = batch.glyphs.get(&cache_key) {
                    *glyph
                } else {
                    let count = image.placement.width as usize * image.placement.height as usize;
                    if count > MAX_GLYPH_PIXELS.saturating_sub(batch.pixels.len()) {
                        continue;
                    }
                    let glyph = Glyph {
                        index: batch.pixels.len() as u32,
                        color: image.content == SwashContent::Color,
                    };
                    match image.content {
                        SwashContent::Color if image.data.len() == count * 4 => {
                            batch.pixels.extend(image.data.chunks_exact(4).map(|rgba| {
                                u32::from_le_bytes([rgba[0], rgba[1], rgba[2], rgba[3]])
                            }));
                        }
                        SwashContent::Mask if image.data.len() == count => {
                            batch
                                .pixels
                                .extend(image.data.iter().map(|&alpha| u32::from(alpha) << 24));
                        }
                        SwashContent::SubpixelMask if image.data.len() == count * 4 => {
                            batch.pixels.extend(
                                image
                                    .data
                                    .chunks_exact(4)
                                    .map(|rgb| u32::from(rgb[0].max(rgb[1]).max(rgb[2])) << 24),
                            );
                        }
                        _ => continue,
                    }
                    batch.glyphs.insert(cache_key, glyph);
                    glyph
                };
            batch.glyph(bounds, glyph, color, clip);
        }
    }
}
