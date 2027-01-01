struct Primitive {
    rect: vec4<f32>,
    geometry: vec4<f32>,
    fill: vec4<f32>,
    accent: vec4<f32>,
    clip: vec4<f32>,
    data: vec4<u32>,
}

struct Canvas {
    size: vec2<f32>,
    srgb_attachment: u32,
}

var<immediate> canvas: Canvas;

struct Raster {
    @builtin(position) position: vec4<f32>,
    @location(0) @interpolate(flat) shape: u32,
}

@vertex fn vertex(@builtin(vertex_index) vertex_index: u32, @builtin(instance_index) index: u32) -> Raster {
    let corners = array(vec2(0.0, 0.0), vec2(1.0, 0.0), vec2(0.0, 1.0),
                        vec2(0.0, 1.0), vec2(1.0, 0.0), vec2(1.0, 1.0));
    let rect = shape_at(index).rect;
    let pixel = rect.xy + rect.zw * corners[vertex_index];
    return Raster(position(pixel), index);
}

fn unpack_rgba(value: u32) -> vec4<f32> {
    return vec4<f32>((vec4(value) >> vec4(0u, 8u, 16u, 24u)) & vec4(255u)) / 255.0;
}

fn coverage(base: u32, offset: u32) -> f32 {
    let packed = pixel_at(base + offset / 4u);
    return f32((packed >> (8u * (offset % 4u))) & 255u) / 255.0;
}

fn symbol_sample(shape: Primitive, point: vec2<u32>) -> vec4<f32> {
    let offset = point.y * shape.data.z + point.x;
    if shape.data.x == 8u {
        return vec4(1.0, 1.0, 1.0, coverage(shape.data.y, offset));
    }
    return unpack_rgba(pixel_at(shape.data.y + offset));
}

fn rounded_distance(p: vec2<f32>, half_size: vec2<f32>, radius: f32) -> f32 {
    let q = abs(p) - half_size + radius;
    return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
}

fn segment_distance(p: vec2<f32>, a: vec2<f32>, b: vec2<f32>) -> f32 {
    let ab = b - a;
    return length(p - a - ab * clamp(dot(p - a, ab) / max(dot(ab, ab), 0.0001), 0.0, 1.0));
}

fn linear(rgb: vec3<f32>) -> vec3<f32> {
    return select(rgb / 12.92, pow((rgb + 0.055) / 1.055, vec3(2.4)), rgb > vec3(0.04045));
}

fn frosted(uv: vec2<f32>, step: vec2<f32>, fill: vec3<f32>, accent: vec3<f32>) -> vec3<f32> {
    // Convolve the canvas highlight with a Gaussian blur in closed form.
    let light = uv - vec2(0.1, 0.0);
    let variance = vec2(1.0) + 6.4 * step * step;
    let field = exp(-dot(light, light * 3.2 / variance)) * inverseSqrt(variance.x * variance.y);
    return mix(fill, accent, 0.74 * field);
}

fn glass(uv: vec2<f32>, size: vec2<f32>, radius: f32, blur: f32, fill: vec3<f32>, accent: vec3<f32>) -> vec3<f32> {
    let point = (uv - 0.5) * size;
    let straight = max(size * 0.5 - radius, vec2(0.0));
    let normal = (point - clamp(point, -straight, straight)) / max(radius, 1.0);
    let edge = min(length(normal), 1.0);
    let rim = smoothstep(0.52, 1.0, edge);
    let refracted = uv - normal * radius * (0.035 + 0.27 * rim * rim) / size;
    let dispersion = normal * min(1.8, radius * 0.025) * rim / size;
    let step = vec2(blur) / size;
    let sample = frosted(refracted, step, fill, accent);
    let glint = smoothstep(0.85, 1.0, edge) * pow(max(dot(normal, vec2(-0.55, -0.835)), 0.0), 2.0);
    let reflection = smoothstep(0.80, 0.94, edge) * (1.0 - smoothstep(0.94, 1.0, edge));
    let caustic = max(dot(normal, vec2(0.4, 0.9165)), 0.0);
    var color = sample;
    if rim > 0.01 {
        color.r = frosted(refracted + dispersion, step, fill, accent).r;
        color.b = frosted(refracted - dispersion, step, fill, accent).b;
    }
    return mix(color, vec3(1.0), glint * 0.30 + reflection * caustic * 0.22);
}

fn earth(shape: Primitive, pixel: vec2<f32>) -> vec4<f32> {
    const pi = 3.14159265;
    let radius = shape.geometry.w;
    let point = (pixel - shape.rect.xy - shape.rect.zw * 0.5) / radius * vec2(1.0, -1.0);
    let alpha = 1.0 - smoothstep(radius - 0.75, radius + 0.75, length(point) * radius);
    let depth = sqrt(max(1.0 - dot(point, point), 0.0));
    let sin_lat = shape.geometry.x;
    let cos_lat = shape.geometry.y;
    let lat = asin(clamp(cos_lat * point.y + sin_lat * depth, -1.0, 1.0));
    let lon = atan2(point.x, cos_lat * depth - sin_lat * point.y) + shape.geometry.z;
    let y = clamp((lat / pi + 0.5) * 60.0, 0.0, 59.999);
    let row = u32(y);
    let middle = (f32(row) + 0.5) * pi / 60.0 - pi * 0.5;
    let columns = max(1.0, floor(120.0 * cos(middle) + 0.5));
    let x = min(fract(lon / (2.0 * pi) + 0.5) * columns, columns - 0.001);
    let column = u32(x);
    let word = pixel_at(shape.data.y + 4u * row + column / 32u);
    let land_cell = (word & (1u << (column % 32u))) != 0u;
    let delta = length(fract(vec2(x, y)) - 0.5);
    let smoothing = clamp(4.0 / (max(depth, 0.25) * radius), 0.015, 0.22);
    let dot_coverage = select(0.0, 1.0 - smoothstep(0.24 - smoothing, 0.24 + smoothing, delta), land_cell);
    let glint = point - vec2(-0.43, 0.48);
    let ocean = mix(shape.accent.rgb, shape.fill.rgb, 0.75 * exp(-2.2 * dot(glint, glint)));
    let land = unpack_rgba(shape.data.z).zyx;
    let grid = min(abs(fract(lat * 6.0 / pi + 0.5) - 0.5), abs(fract(lon * 6.0 / pi + 0.5) - 0.5));
    let rule = 1.0 - smoothstep(0.0, 0.035, grid);
    let coast = (0.12 * rule + 0.82 * dot_coverage) * smoothstep(0.02, 0.35, depth);
    return vec4(mix(ocean, land, coast), alpha);
}

@fragment fn fragment(input: Raster) -> @location(0) vec4<f32> {
    let shape = shape_at(input.shape);
    let pixel = fragment_pixel(input.position.xy);
    if any(pixel < shape.clip.xy) || any(pixel >= shape.clip.zw) { discard; }
    var rgb = shape.fill.rgb;
    var alpha = shape.fill.a;
    let kind = shape.data.x;
    if kind == 6u {
        let sample = earth(shape, pixel);
        rgb = sample.rgb;
        alpha = sample.a;
    } else if kind == 2u {
        let xy = vec2<u32>(pixel - shape.rect.xy);
        let offset = xy.y * shape.data.z + xy.x;
        if shape.data.w != 0u {
            let sample = unpack_rgba(pixel_at(shape.data.y + offset));
            rgb = sample.rgb;
            alpha *= sample.a;
        } else {
            alpha *= coverage(shape.data.y, offset);
        }
    } else if kind == 5u || kind == 8u {
        let side = shape.data.z;
        let uv = clamp((pixel - shape.rect.xy) / shape.rect.zw, vec2(0.0), vec2(1.0));
        let pos = uv * f32(side - 1u);
        let lo = vec2<u32>(pos);
        let hi = min(lo + vec2(1u), vec2(side - 1u));
        let top = mix(symbol_sample(shape, lo), symbol_sample(shape, vec2(hi.x, lo.y)), fract(pos.x));
        let bottom = mix(symbol_sample(shape, vec2(lo.x, hi.y)), symbol_sample(shape, hi), fract(pos.x));
        let sample = mix(top, bottom, fract(pos.y));
        if shape.data.w == 0u { rgb = sample.rgb; }
        alpha *= sample.a;
    } else if kind == 1u {
        let sdf = segment_distance(pixel, shape.geometry.xy, shape.geometry.zw) - shape.accent.x;
        alpha *= 1.0 - smoothstep(-0.75, 0.75, sdf);
    } else if kind == 4u {
        let radius = shape.rect.z * 0.5;
        let point = pixel - (shape.rect.xy + shape.rect.zw * 0.5);
        let angle = atan2(point.y, point.x) + shape.geometry.x;
        let silhouette = radius * (0.79 + 0.16 * cos(8.0 * angle));
        alpha *= 1.0 - smoothstep(-0.75, 0.75, length(point) - silhouette);
    } else {
        let inset = shape.geometry.y;
        let size = max(shape.rect.zw - 2.0 * inset, vec2(0.0));
        let relative = pixel - shape.rect.xy - inset;
        let sdf = rounded_distance(relative - size * 0.5, size * 0.5, shape.geometry.x);
        let uv = clamp(relative / max(size, vec2(1.0)), vec2(0.0), vec2(1.0));
        if kind == 7u {
            alpha *= smoothstep(-0.75, 0.75, sdf + shape.geometry.z);
        }
        if kind == 3u {
            let step = vec2(shape.geometry.z) / max(size, vec2(1.0));
            if shape.geometry.w == 2.0 {
                rgb = frosted(uv, step, shape.fill.rgb, shape.accent.rgb);
            } else if shape.geometry.w == 1.0 {
                let coat = frosted(uv, step, shape.fill.rgb, shape.accent.rgb);
                let reflection = (1.0 - smoothstep(0.0, 0.54, uv.y)) * 0.22;
                rgb = mix(coat, vec3(1.0), reflection);
            } else {
                rgb = glass(uv, max(size, vec2(1.0)), shape.geometry.x, shape.geometry.z, shape.fill.rgb, shape.accent.rgb);
            }
        } else {
            rgb = mix(shape.fill.rgb, shape.accent.rgb, uv.y);
        }
        alpha *= 1.0 - smoothstep(-0.75, 0.75, sdf);
    }
    if canvas.srgb_attachment != 0u { rgb = linear(rgb); }
    return vec4(rgb, alpha);
}
