@group(0) @binding(0) var<storage, read> shapes: array<Primitive>;
@group(0) @binding(1) var<storage, read> glyphs: array<u32>;

fn shape_at(index: u32) -> Primitive {
    return shapes[index];
}

fn pixel_at(index: u32) -> u32 {
    return glyphs[index];
}

fn position(pixel: vec2<f32>) -> vec4<f32> {
    return vec4(pixel / canvas.size * 2.0 - 1.0, 0.0, 1.0);
}

fn fragment_pixel(pixel: vec2<f32>) -> vec2<f32> {
    return pixel;
}
