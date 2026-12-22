#include <flutter/runtime_effect.glsl>

// Every colour change of the photo editor in one pass: what is seen while a
// slider moves is what is saved.

precision highp float;

uniform vec2 uSize;      // drawn size
uniform vec2 uTexel;     // one pixel of the picture, 0..1
uniform vec4 uCrop;      // centre and half size of what is kept, 0..1
uniform vec4 uTone;      // brightness, contrast, highlights, shadows
uniform vec4 uColor;     // saturation, warmth, tint, sepia
uniform vec4 uDetail;    // sharpness, clarity, vignette, grain
uniform vec4 uMisc;      // fade, one colour on (0/1), its hue 0..1, width
uniform vec4 uHue[8];    // hue shift, saturation, lightness, unused
uniform vec4 uSpot[4];   // centre, radius, on (0/1)
uniform vec4 uSpotTone[4]; // brightness, contrast, saturation, warmth

uniform sampler2D uImage;
uniform sampler2D uBlur;
uniform sampler2D uCurve;

out vec4 fragColor;

const vec3 kLuma = vec3(0.299, 0.587, 0.114);

vec3 toHsv(vec3 c) {
  vec4 k = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
  vec4 p = mix(vec4(c.bg, k.wz), vec4(c.gb, k.xy), step(c.b, c.g));
  vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
  float d = q.x - min(q.w, q.y);
  float e = 1.0e-6;
  return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + e)), d / (q.x + e), q.x);
}

vec3 toRgb(vec3 c) {
  vec3 p = abs(fract(c.xxx + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
  return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

float around(float a, float b) {
  float d = abs(a - b);
  return min(d, 1.0 - d);
}

vec3 gammaOf(vec3 c, float v) {
  return pow(max(c, vec3(1.0e-5)), vec3(exp2(-v)));
}

vec3 contrastOf(vec3 c, float v) {
  float k = v > 0.0 ? 1.0 + v : 1.0 + 0.7 * v;
  return clamp((c - 0.5) * k + 0.5, 0.0, 1.0);
}

vec3 warmOf(vec3 c, float w) {
  return clamp(c * vec3(1.0 + 0.22 * w, 1.0 + 0.03 * w, 1.0 - 0.22 * w), 0.0, 1.0);
}

vec3 picture(vec2 uv) {
  vec4 t = texture(uImage, uv);
  return t.a > 0.0 ? t.rgb / t.a : t.rgb;
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec4 src = texture(uImage, uv);
  vec3 c = src.a > 0.0 ? src.rgb / src.a : src.rgb;

  if (uDetail.x != 0.0) {
    vec3 n = (picture(uv + vec2(uTexel.x, 0.0)) + picture(uv - vec2(uTexel.x, 0.0)) +
              picture(uv + vec2(0.0, uTexel.y)) + picture(uv - vec2(0.0, uTexel.y))) * 0.25;
    float k = uDetail.x > 0.0 ? uDetail.x * 1.8 : uDetail.x;
    c = clamp(c + (c - n) * k, 0.0, 1.0);
  }

  float soft = dot(texture(uBlur, uv).rgb, kLuma);
  if (uDetail.y != 0.0) {
    c = clamp(c + (dot(c, kLuma) - soft) * uDetail.y * 0.8, 0.0, 1.0);
  }

  if (uTone.x != 0.0) c = gammaOf(c, uTone.x * 1.3);
  if (uTone.z != 0.0) c = gammaOf(c, uTone.z * 1.4 * soft * soft);
  if (uTone.w != 0.0) c = gammaOf(c, uTone.w * 1.4 * (1.0 - soft) * (1.0 - soft));
  if (uTone.y != 0.0) c = contrastOf(c, uTone.y);

  if (uColor.y != 0.0) c = warmOf(c, uColor.y);
  if (uColor.z != 0.0) {
    c = clamp(c * vec3(1.0 + 0.08 * uColor.z, 1.0 - 0.16 * uColor.z, 1.0 + 0.08 * uColor.z), 0.0, 1.0);
  }

  c = vec3(texture(uCurve, vec2((c.r * 255.0 + 0.5) / 256.0, 0.5)).r,
           texture(uCurve, vec2((c.g * 255.0 + 0.5) / 256.0, 0.5)).g,
           texture(uCurve, vec2((c.b * 255.0 + 0.5) / 256.0, 0.5)).b);

  // Colours one by one: each of the eight fades into its neighbours, greys
  // stay as they are.
  vec3 hsv = toHsv(c);
  float hue = hsv.x;
  vec3 change = vec3(0.0);
  for (int i = 0; i < 8; i++) {
    float w = max(0.0, 1.0 - around(hue, float(i) / 8.0) * 8.0);
    change += uHue[i].xyz * w;
  }
  if (change != vec3(0.0)) {
    float w = smoothstep(0.03, 0.2, hsv.y);
    hsv.x = fract(hsv.x + change.x * 0.125 * w + 1.0);
    hsv.y = clamp(hsv.y * (1.0 + change.y * w), 0.0, 1.0);
    c = toRgb(hsv);
    c = gammaOf(c, change.z * w);
  }

  float l = dot(c, kLuma);
  if (uColor.x != 0.0) c = clamp(mix(vec3(l), c, 1.0 + uColor.x), 0.0, 1.0);
  if (uMisc.y > 0.5) {
    float w = (1.0 - smoothstep(uMisc.w * 0.7, uMisc.w * 1.3 + 0.01, around(hue, uMisc.z)))
        * smoothstep(0.08, 0.25, hsv.y);
    c = mix(vec3(l), c, w);
  }
  if (uColor.w != 0.0) {
    c = mix(c, clamp(vec3(l) * vec3(1.12, 0.95, 0.72) + 0.02, 0.0, 1.0), uColor.w);
  }

  vec2 px = uv / uTexel;
  float side = min(1.0 / uTexel.x, 1.0 / uTexel.y);
  for (int i = 0; i < 4; i++) {
    if (uSpot[i].w > 0.5) {
      float d = distance(px, uSpot[i].xy / uTexel) / (uSpot[i].z * side + 1.0e-4);
      float w = 1.0 - smoothstep(0.3, 1.0, d);
      if (w > 0.0) {
        vec4 t = uSpotTone[i] * w;
        c = contrastOf(gammaOf(c, t.x * 1.3), t.y);
        c = clamp(mix(vec3(dot(c, kLuma)), c, 1.0 + t.z), 0.0, 1.0);
        c = warmOf(c, t.w);
      }
    }
  }

  if (uMisc.x != 0.0) c = mix(c, c * 0.8 + 0.14, uMisc.x);
  if (uDetail.z != 0.0) {
    float d = length((uv - uCrop.xy) / max(uCrop.zw, vec2(1.0e-4))) / 1.4142;
    float w = smoothstep(0.35, 1.0, d);
    c = uDetail.z > 0.0 ? c * (1.0 - w * uDetail.z * 0.9)
                        : mix(c, vec3(1.0), w * -uDetail.z * 0.9);
  }
  if (uDetail.w > 0.0) {
    // In pixels of a picture 1000 wide, so a small preview has it too.
    vec2 g = floor(px / side * 900.0);
    float n = fract(sin(dot(g, vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
    c = clamp(c + n * uDetail.w * 0.35, 0.0, 1.0);
  }

  fragColor = vec4(clamp(c, 0.0, 1.0) * src.a, src.a);
}
