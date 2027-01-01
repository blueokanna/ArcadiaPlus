@group(0) @binding(0) var shapes: texture_2d<u32>;
@group(0) @binding(1) var glyphs: texture_2d<u32>;

fn texel(index: u32) -> vec2<i32> {
    return vec2<i32>(i32(index % texture_width), i32(index / texture_width));
}

fn shape_at(index: u32) -> Primitive {
    let first = 6u * index;
    return Primitive(
        bitcast<vec4<f32>>(textureLoad(shapes, texel(first), 0)),
        bitcast<vec4<f32>>(textureLoad(shapes, texel(first + 1u), 0)),
        bitcast<vec4<f32>>(textureLoad(shapes, texel(first + 2u), 0)),
        bitcast<vec4<f32>>(textureLoad(shapes, texel(first + 3u), 0)),
        bitcast<vec4<f32>>(textureLoad(shapes, texel(first + 4u), 0)),
        textureLoad(shapes, texel(first + 5u), 0),
    );
}

fn pixel_at(index: u32) -> u32 {
    return textureLoad(glyphs, texel(index), 0).r;
}

fn position(pixel: vec2<f32>) -> vec4<f32> {
    let ndc = pixel / canvas.size * 2.0 - 1.0;
    return vec4(ndc.x, -ndc.y, 0.0, 1.0);
}

fn fragment_pixel(pixel: vec2<f32>) -> vec2<f32> {
    return vec2(pixel.x, canvas.size.y - pixel.y);
}
