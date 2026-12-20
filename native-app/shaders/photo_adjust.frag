#version 460 core
// Photo Editor light and colour adjustments, run on the GPU.
// The maths follows the web app's Photo Editor (photo_editor.js, processCanvas),
// working in 0..255 like the canvas version so both give the same look.

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uExposure;
uniform float uBrightness;
uniform float uContrast;
uniform float uHighlights;
uniform float uShadows;
uniform float uSaturation;
uniform float uVibrance;
uniform float uWarmth;
uniform float uTint;
uniform float uFade;
uniform float uSharpen;
uniform float uVignette;
uniform float uGrain;
uniform float uMode;   // 0 colour, 1 black and white, 2 sepia
uniform float uFlipY;  // 1 when this GPU backend stores render targets upside down
uniform sampler2D uImage;

out vec4 fragColor;

float hash(vec2 p) {
  return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

vec3 straight(vec4 s) {
  return s.a > 0.0 ? s.rgb / s.a : vec3(0.0);
}

void main() {
  vec2 pos = FlutterFragCoord().xy;
  vec2 uv = pos / uSize;
  if (uFlipY > 0.5) {
    uv.y = 1.0 - uv.y;
  }
  vec4 src = texture(uImage, uv);
  vec3 c = straight(src) * 255.0;

  if (uSharpen > 0.0) {
    float r = max(1.0, 0.0012 * max(uSize.x, uSize.y));
    vec2 px = vec2(r) / uSize;
    vec3 n = straight(texture(uImage, uv + vec2(px.x, 0.0)))
           + straight(texture(uImage, uv - vec2(px.x, 0.0)))
           + straight(texture(uImage, uv + vec2(0.0, px.y)))
           + straight(texture(uImage, uv - vec2(0.0, px.y)));
    vec3 blurred = (n * 255.0 + c) / 5.0;
    c = c + (uSharpen / 100.0 * 1.6) * (c - blurred);
  }

  c = c * pow(2.0, uExposure / 50.0) + uBrightness * 1.1;

  float cc = uContrast * 2.55;
  if (cc != 0.0) {
    float cf = (259.0 * (cc + 255.0)) / (255.0 * (259.0 - cc));
    c = cf * (c - 128.0) + 128.0;
  }

  float sh = uShadows * 0.55;
  float hi = uHighlights * 0.55;
  if (sh != 0.0 || hi != 0.0) {
    float l = clamp(dot(c, vec3(0.299, 0.587, 0.114)) / 255.0, 0.0, 1.0);
    c += sh * (1.0 - l) * (1.0 - l) + hi * l * l;
  }

  float wa = uWarmth * 0.45;
  c.r += wa;
  c.b -= wa;
  float ti = uTint * 0.45;
  c.g -= ti;
  c.r += ti * 0.5;
  c.b += ti * 0.5;

  float sat = uSaturation / 100.0;
  float vib = uVibrance / 100.0;
  if (sat != 0.0 || vib != 0.0) {
    float gy = dot(c, vec3(0.299, 0.587, 0.114));
    float sf = 1.0 + sat;
    if (vib != 0.0) {
      float mx = max(c.r, max(c.g, c.b));
      float mn = min(c.r, min(c.g, c.b));
      sf *= 1.0 + vib * (1.0 - clamp((mx - mn) / 255.0, 0.0, 1.0));
    }
    c = vec3(gy) + (c - vec3(gy)) * sf;
  }

  if (uMode > 0.5 && uMode < 1.5) {
    c = vec3(dot(c, vec3(0.299, 0.587, 0.114)));
  } else if (uMode > 1.5) {
    c = vec3(dot(c, vec3(0.393, 0.769, 0.189)), dot(c, vec3(0.349, 0.686, 0.168)), dot(c, vec3(0.272, 0.534, 0.131)));
  }

  float fd = uFade / 100.0;
  if (fd > 0.0) {
    c = c * (1.0 - 0.22 * fd) + vec3(34.0, 30.0, 28.0) * fd;
  }

  float vg = uVignette / 100.0;
  if (vg > 0.0) {
    vec2 d = (pos - uSize * 0.5) / (uSize * 0.5);
    float dd = (d.x * d.x + d.y * d.y) / 2.0;
    float t = clamp((dd - 0.12) / 0.88, 0.0, 1.0);
    c *= 1.0 - vg * 0.85 * t * t * (3.0 - 2.0 * t);
  }

  float gr = uGrain / 100.0;
  if (gr > 0.0) {
    c += (hash(floor(pos)) - 0.5) * gr * 70.0;
  }

  c = clamp(c / 255.0, 0.0, 1.0);
  fragColor = vec4(c * src.a, src.a);
}
