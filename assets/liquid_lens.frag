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
  // Bend the frosted backdrop most strongly along the curved rim.
  float bend = 0.06 + 0.24 * smoothstep(0.56, 1.0, r);
  vec2 uv = (p - normal * (radius * bend) + halfSize) / uSize;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  vec4 color = texture(uBackdrop, uv);
  float light = max(dot(normal, vec2(-0.55, -0.835)), 0.0);
  float glint = smoothstep(0.84, 1.0, r) * light * light;
  fragColor = vec4(mix(color.rgb, vec3(color.a), glint * 0.48), color.a);
}
