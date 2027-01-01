use std::io::Cursor;

use image::{ImageFormat, ImageReader, Limits};

const MAX_PIXELS: u64 = 24_000_000;
const MAX_EDGE: u32 = 8192;
const SCAN_EDGE: u32 = 1600;
pub(crate) const MAX_TEXT: usize = 8192;

pub(super) fn format(bytes: &[u8]) -> Option<ImageFormat> {
    if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        Some(ImageFormat::Png)
    } else if bytes.starts_with(b"\xff\xd8\xff") {
        Some(ImageFormat::Jpeg)
    } else {
        None
    }
}

pub(super) fn decode(bytes: &[u8], format: ImageFormat) -> Result<String, String> {
    let invalid = "Could not read the QR image";
    let reader = || ImageReader::with_format(Cursor::new(bytes), format);
    let (width, height) = reader().into_dimensions().map_err(|_| invalid)?;
    if width == 0
        || height == 0
        || width.max(height) > MAX_EDGE
        || u64::from(width) * u64::from(height) > MAX_PIXELS
    {
        return Err("The QR image exceeds the dimension limit".into());
    }
    let mut reader = reader();
    let mut limits = Limits::default();
    limits.max_image_width = Some(MAX_EDGE);
    limits.max_image_height = Some(MAX_EDGE);
    limits.max_alloc = Some(MAX_PIXELS * 8);
    reader.limits(limits);
    let image = reader.decode().map_err(|_| invalid)?;
    let image = if width.max(height) > SCAN_EDGE {
        image.thumbnail(SCAN_EDGE, SCAN_EDGE)
    } else {
        image
    };
    let (width, height) = (image.width() as usize, image.height() as usize);
    let mut raster = image.into_rgba8().into_raw();
    for index in 0..width * height {
        let pixel = &raster[index * 4..index * 4 + 4];
        let gray = (u16::from(pixel[0]) + u16::from(pixel[1]) * 2 + u16::from(pixel[2])) / 4;
        let alpha = u16::from(pixel[3]);
        raster[index] = ((gray * alpha + 255 * (255 - alpha)) / 255) as u8;
    }
    raster.truncate(width * height);
    let mut decoder = quircs::Quirc::default();
    let mut payload = scan(&mut decoder, width, height, &raster)?;
    if payload.is_none() {
        raster.iter_mut().for_each(|value| *value = 255 - *value);
        payload = scan(&mut decoder, width, height, &raster)?;
    }
    payload.ok_or_else(|| "No supported QR code was found in the image".into())
}

#[cfg(target_os = "android")]
pub(crate) fn scan_luma(
    pixels: &[u8],
    width: usize,
    height: usize,
    stride: usize,
) -> Option<String> {
    use std::cell::RefCell;

    thread_local! {
        static SCANNER: RefCell<(quircs::Quirc, Vec<u8>)> = RefCell::default();
    }

    if width == 0 || height == 0 || width.max(height) > SCAN_EDGE as usize || stride < width {
        return None;
    }
    let length = (height - 1).checked_mul(stride)?.checked_add(width)?;
    let pixels = pixels.get(..length)?;
    SCANNER.with_borrow_mut(|(decoder, contiguous)| {
        let raster = if stride == width {
            pixels
        } else {
            contiguous.clear();
            for row in pixels.chunks(stride) {
                contiguous.extend_from_slice(&row[..width]);
            }
            contiguous.as_slice()
        };
        scan(decoder, width, height, raster).ok().flatten()
    })
}

fn scan(
    decoder: &mut quircs::Quirc,
    width: usize,
    height: usize,
    raster: &[u8],
) -> Result<Option<String>, String> {
    let mut payload = None;
    for code in decoder.identify(width, height, raster).flatten() {
        let Ok(decoded) = code.decode() else { continue };
        if decoded.payload.len() > MAX_TEXT {
            continue;
        }
        let Ok(text) = String::from_utf8(decoded.payload) else {
            continue;
        };
        if text.trim().is_empty() {
            continue;
        }
        if payload.as_ref().is_some_and(|previous| previous != &text) {
            return Err("Choose an image containing one QR code".into());
        }
        payload = Some(text);
    }
    Ok(payload)
}
