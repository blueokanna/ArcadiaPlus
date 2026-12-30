#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform sampler2D uBackdrop;
out vec4 fragColor;

void main() {
  vec2 halfSize = 0.5 * uSize;
  vec2 p = FlutterFragCoord().xy - halfSize;
  float radius = min(halfSize.x, halfSize.y);
  vec2 segment = halfSize - vec2(radius);
  vec2 normal = (p - clamp(p, -segment, segment)) / max(radius, 1.0);
  float r = min(length(normal), 1.0);
  float rim = smoothstep(0.52, 1.0, r);
  float bend = 0.035 + 0.27 * rim * rim;
  vec2 uv = (p - normal * (radius * bend) + halfSize) / uSize;
  vec2 dispersion = normal * (min(1.8, radius * 0.025) * rim) / uSize;

  // BackdropFilter supplies a render-target texture in the same orientation
  // as FlutterFragCoord. Flipping it here also mirrors the sampled content.
  vec4 color = texture(uBackdrop, uv);
  color.r = min(texture(uBackdrop, uv + dispersion).r, color.a);
  color.b = min(texture(uBackdrop, uv - dispersion).b, color.a);
  float light = max(dot(normal, vec2(-0.55, -0.835)), 0.0);
  float caustic = max(dot(normal, vec2(0.4, 0.9165)), 0.0);
  float glint = smoothstep(0.85, 1.0, r) * light * light;
  float reflection = smoothstep(0.80, 0.94, r) * (1.0 - smoothstep(0.94, 1.0, r));
  fragColor = vec4(mix(color.rgb, vec3(color.a), glint * 0.56 + reflection * caustic * 0.36), color.a);
}
