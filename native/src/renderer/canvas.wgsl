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

@group(0) @binding(0) var<storage, read> shapes: array<Primitive>;
@group(0) @binding(1) var<storage, read> glyphs: array<u32>;
var<immediate> canvas: Canvas;

struct Raster {
    @builtin(position) position: vec4<f32>,
    @location(0) @interpolate(flat) shape: u32,
}

@vertex fn vertex(@builtin(vertex_index) vertex_index: u32, @builtin(instance_index) index: u32) -> Raster {
    let corners = array(vec2(0.0, 0.0), vec2(1.0, 0.0), vec2(0.0, 1.0),
                        vec2(0.0, 1.0), vec2(1.0, 0.0), vec2(1.0, 1.0));
    let rect = shapes[index].rect;
    let pixel = rect.xy + rect.zw * corners[vertex_index];
    return Raster(vec4(pixel / canvas.size * 2.0 - 1.0, 0.0, 1.0), index);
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

@fragment fn fragment(input: Raster) -> @location(0) vec4<f32> {
    let shape = shapes[input.shape];
    let pixel = input.position.xy;
    if any(pixel < shape.clip.xy) || any(pixel >= shape.clip.zw) { discard; }
    var rgb = shape.fill.rgb;
    var alpha = shape.fill.a;
    let kind = shape.data.x;
    if kind == 2u {
        let xy = vec2<u32>(pixel - shape.rect.xy);
        let sample = unpack4x8unorm(glyphs[shape.data.y + xy.y * shape.data.z + xy.x]);
        if shape.data.w != 0u { rgb = sample.rgb; }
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
        if kind == 3u {
            rgb = glass(uv, max(size, vec2(1.0)), shape.geometry.x, shape.geometry.z, shape.fill.rgb, shape.accent.rgb);
        } else {
            rgb = mix(shape.fill.rgb, shape.accent.rgb, uv.y);
        }
        alpha *= 1.0 - smoothstep(-0.75, 0.75, sdf);
    }
    if canvas.srgb_attachment != 0u { rgb = linear(rgb); }
    return vec4(rgb, alpha);
}
