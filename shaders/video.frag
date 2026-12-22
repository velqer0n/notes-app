#include <flutter/runtime_effect.glsl>

// The colours of a playing video, through a table of 32 steps for each of
// red, green and blue: the same table the phone saves the video with.

precision highp float;

uniform vec2 uSize;   // of the frame; set by the engine for a filter
uniform float uTurn;  // 1 as a filter: its picture is upside down on OpenGL

uniform sampler2D uImage;
uniform sampler2D uTable;

out vec4 fragColor;

vec3 at(float r, float g, float b) {
  return texture(uTable, vec2((b * 31.0 + 0.5) / 32.0,
                              (r * 32.0 + g * 31.0 + 0.5) / 1024.0)).rgb;
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
#ifdef IMPELLER_TARGET_OPENGLES
  if (uTurn > 0.5) uv.y = 1.0 - uv.y;
#endif
  vec4 src = texture(uImage, uv);
  vec3 c = src.a > 0.0 ? clamp(src.rgb / src.a, 0.0, 1.0) : vec3(0.0);
  float r = c.r * 31.0;
  float low = min(floor(r), 30.0);
  c = mix(at(low, c.g, c.b), at(low + 1.0, c.g, c.b), r - low);
  fragColor = vec4(c * src.a, src.a);
}
