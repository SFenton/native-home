import Foundation

/// Runtime MSL source: the shared corpus body plus a tiny Metal prelude.
public enum SceneShaderSource {
    public static let body = #"""
#define LOOP 244.0
#define TAU 6.28318530718

float hash1(float n) { float p = fract(n * 0.1031); p *= p + 33.33; p *= p + p; return fract(p); }
float hash2(float2 v) { float3 p = fract(float3(v.x, v.y, v.x) * 0.1031); p += dot(p, p.yzx + 33.33); return fract((p.x + p.y) * p.z); }
float cyc(float t, float n) { return TAU * fract(t * n / LOOP); }
float2 drift(float t, float n, float r) { return r * float2(cos(cyc(t, n)), sin(cyc(t, n))); }

float vnoise(float2 p) {
  float2 i = floor(p); float2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash2(i), hash2(i + float2(1.0, 0.0)), f.x), mix(hash2(i + float2(0.0, 1.0)), hash2(i + float2(1.0, 1.0)), f.x), f.y);
}
float fbm(float2 p) {
  float v = 0.0; float a = 0.5;
  for (int i = 0; i < 4; i++) { v += a * vnoise(p); p = float2(1.6 * p.x - 1.2 * p.y, 1.2 * p.x + 1.6 * p.y) + 17.0; a *= 0.5; }
  return v;
}

float cloudBank(float2 p, float t, float scale, float n, float seed) {
  float2 q = p * float2(scale * 0.55, scale) + drift(t, n, 1.1) + seed;
  return smoothstep(0.42, 0.86, fbm(q + 0.6 * fbm(q + seed)));
}
float rainLayer(float2 p, float t, float cols, float rate, float len, float seed) {
  p.x += p.y * 0.13;
  float g = p.x * cols; float c = floor(g); float h = hash1(c + seed);
  float n = floor(LOOP * rate * (0.8 + 0.4 * h));
  float y = fract(p.y - fract(t * n / LOOP) + h * 7.3);
  float x = fract(g) - 0.5 - 0.5 * (hash1(c * 1.7 + seed + 3.0) - 0.5);
  float body = smoothstep(0.0, len, y) * (1.0 - smoothstep(len, len + 0.012, y));
  return body * (1.0 - smoothstep(0.02, 0.07, abs(x))) * (0.5 + 0.5 * h);
}
float snowLayer(float2 p, float t, float rows, float turns, float size, float seed) {
  float span = 32.0;
  float2 g = float2(p.x * rows, p.y * rows - fract(t * turns / LOOP) * span);
  float2 id = floor(g); float2 key = float2(id.x, id.y - span * floor(id.y / span)) + seed;
  float h = hash2(key); float k = hash2(key + 19.7);
  float2 c = float2(0.5 + 0.28 * (h - 0.5), 0.5 + 0.4 * (k - 0.5));
  c.x += 0.16 * sin(cyc(t, 20.0 + floor(h * 24.0)) + TAU * k);
  float2 d = fract(g) - c; float r = length(d); float a = length(d) > 1e-5 ? atan2(d.y, d.x) : 0.0 + TAU * h;
  float arms = 0.72 + 0.28 * abs(cos(3.0 * a));
  float s = size * (0.6 + 0.6 * k);
  return (1.0 - smoothstep(s * 0.35, s * arms, r)) * (0.45 + 0.55 * h);
}
float starField(float2 p, float t) {
  float2 g = (p + drift(t, 1.0, 0.02)) * 17.0; float2 id = floor(g); float h = hash2(id);
  float2 c = float2(0.2 + 0.6 * hash2(id + 5.1), 0.2 + 0.6 * hash2(id + 9.3));
  float s = 0.03 + 0.05 * h * h;
  return step(0.62, h) * (1.0 - smoothstep(s * 0.3, s, length(fract(g) - c))) * (0.75 + 0.25 * sin(cyc(t, 30.0 + floor(h * 40.0)) + TAU * h));
}
float wisp(float2 p, float t, float y, float n, float seed) {
  float ph = fract(t * n / LOOP + seed);
  float line = y + 0.035 * sin(p.x * 5.0 + seed * 9.0) + 0.02 * sin(p.x * 11.0 + cyc(t, n));
  float d = abs(p.y - line); float x = p.x - (ph * 2.0 - 0.75);
  float along = smoothstep(-0.55, -0.1, x) * (1.0 - smoothstep(0.0, 0.3, x));
  return along * (0.55 * (1.0 - smoothstep(0.0, 0.004, d)) + 0.3 * (1.0 - smoothstep(0.0, 0.03, d))) * sin(3.14159265 * ph);
}
float strike(float c, float at) { return smoothstep(at - 0.9, at, c) * (1.0 - smoothstep(at, at + 1.3, c)); }

float3 scene(int kind, float2 uv, float aspect, float t, float3 top, float3 bottom) {
  float2 p = float2(uv.x * aspect, uv.y);
  float3 c = mix(top, bottom, smoothstep(0.0, 1.0, uv.y));
  float high = 1.0 - smoothstep(0.25, 0.95, uv.y);
  if (kind == 0) {
    float2 d = p - float2(aspect * 0.82, 0.06); float r = length(d); float a = length(d) > 1e-5 ? atan2(d.y, d.x) : 0.0;
    float glow = exp(-r * 3.2) * (0.92 + 0.08 * sin(cyc(t, 9.0)));
    float rays = pow(max(0.0, 0.5 + 0.5 * sin(a * 9.0 + 1.5 * sin(cyc(t, 2.0)))), 3.0) * exp(-r * 1.9);
    c += float3(1.0, 0.78, 0.42) * (0.5 * glow + 0.1 * rays);
    c = mix(c, float3(0.55, 0.68, 0.86), 0.16 * cloudBank(p, t, 2.2, 2.0, 3.0) * high);
  } else if (kind == 1) {
    c += float3(0.16, 0.2, 0.42) * 0.5 * exp(-length(p - float2(aspect * 0.78, 0.1)) * 3.0);
    c += float3(0.86, 0.9, 1.0) * 0.75 * starField(p, t) * (1.0 - smoothstep(0.55, 1.0, uv.y));
    c = mix(c, float3(0.1, 0.12, 0.26), 0.3 * cloudBank(p, t, 1.7, 1.0, 8.0));
  } else if (kind == 2) {
    c = mix(c, float3(0.5, 0.57, 0.66), 0.5 * cloudBank(p, t, 2.0, 3.0, 1.0) * (0.35 + 0.65 * high));
    c = mix(c, float3(0.16, 0.2, 0.28), 0.4 * cloudBank(p + 0.3, t, 3.1, 5.0, 12.0));
  } else if (kind == 3) {
    float a = fbm(float2(p.x * 1.1, p.y * 4.0) + drift(t, 6.0, 0.9)); float b = fbm(float2(p.x * 1.7, p.y * 6.0) - drift(t, 4.0, 0.8) + 7.0);
    c = mix(c, float3(0.56, 0.6, 0.64), 0.55 * smoothstep(0.3, 0.75, a) * (0.5 + 0.5 * uv.y));
    c = mix(c, float3(0.44, 0.48, 0.53), 0.4 * smoothstep(0.35, 0.8, b));
  } else if (kind == 4 || kind == 5) {
    float s = kind == 5 ? 1.0 : 0.0;
    c = mix(c, float3(0.1, 0.13, 0.2), 0.5 * cloudBank(p, t, 2.1, 4.0 + 2.0 * s, 4.0) * high);
    if (kind == 5) {
      float k = t - 61.0 * floor(t / 61.0);
      float n = cloudBank(p, t, 2.6, 5.0, 21.0);
      float l = strike(k, 9.0) * exp(-3.2 * length(p - float2(aspect * 0.28, 0.12))) + 1.2 * strike(k, 28.0) * exp(-3.0 * length(p - float2(aspect * 0.74, 0.2))) + strike(k, 54.0) * exp(-3.4 * length(p - float2(aspect * 0.5, 0.08)));
      c += float3(0.62, 0.64, 0.9) * l * (0.35 + 0.65 * n);
    }
    float r = 0.5 * rainLayer(p, t, 34.0, 0.9 + 0.2 * s, 0.07 + 0.02 * s, 1.0) + 0.8 * rainLayer(p * 0.72, t, 24.0, 1.1 + 0.25 * s, 0.1 + 0.03 * s, 31.0) + rainLayer(p * 0.5, t, 17.0, 1.35 + 0.3 * s, 0.14 + 0.03 * s, 67.0);
    c += float3(0.62, 0.74, 0.9) * (0.34 + 0.1 * s) * r;
  } else if (kind == 6) {
    c = mix(c, float3(0.42, 0.5, 0.6), 0.35 * cloudBank(p, t, 1.8, 2.0, 15.0) * high);
    float f = 0.5 * snowLayer(p, t, 17.0, 9.0, 0.12, 2.0) + 0.75 * snowLayer(p, t, 11.0, 8.0, 0.15, 40.0) + snowLayer(p, t, 7.0, 7.0, 0.17, 80.0);
    c += float3(0.86, 0.92, 1.0) * 0.5 * f;
  } else if (kind == 7) {
    c = mix(c, float3(0.3, 0.52, 0.56), 0.3 * smoothstep(0.35, 0.8, fbm(float2(p.x * 1.2, p.y * 5.0) + drift(t, 8.0, 1.2))));
    c += float3(0.8, 0.95, 0.96) * 0.6 * (wisp(p, t, 0.16, 27.0, 0.05) + wisp(p, t, 0.34, 21.0, 0.42) + wisp(p, t, 0.57, 24.0, 0.71) + wisp(p, t, 0.79, 18.0, 0.27));
  } else if (kind == 8) {
    float h = fbm(float2(p.x * 1.6, p.y * 2.6) + drift(t, 5.0, 1.0));
    c += float3(0.6, 0.26, 0.08) * 0.4 * smoothstep(0.35, 0.85, h) * (0.85 + 0.15 * sin(cyc(t, 24.0)));
  } else {
    c += float3(0.2, 0.26, 0.36) * 0.35 * smoothstep(0.3, 0.8, fbm(p * 1.3 + drift(t, 2.0, 0.8)));
  }
  return c;
}

float3 atmosphere(int from, int to, float mixing, float2 uv, float2 size, float t, float3 fromTop, float3 fromBottom, float3 toTop, float3 toBottom) {
  float aspect = size.x / max(size.y, 1.0);
  float3 c = scene(to, uv, aspect, t, toTop, toBottom);
  if (mixing < 1.0) { c = mix(scene(from, uv, aspect, t, fromTop, fromBottom), c, mixing); }
  c = clamp(c, 0.0, 1.0);
  float l = dot(pow(c, float3(2.2, 2.2, 2.2)), float3(0.2126, 0.7152, 0.0722));
  if (l > 0.168) { c *= pow(0.168 / l, 1.0 / 2.2); }
  return c + (hash2(uv * size + 0.5) - 0.5) / 255.0;
}
"""# + "\n"
    public static let prelude = #"""
#include <metal_stdlib>
using namespace metal;
#define mod(x, y) fmod(x, y)
"""#
    public static let metal = prelude + "\n" + body + #"""

struct SceneVertex { float4 position [[position]]; float2 uv; };
struct SceneUniforms { float2 size; float time; int from; int to; float mixing; float3 fromTop; float3 fromBottom; float3 toTop; float3 toBottom; };
vertex SceneVertex sceneVertex(uint index [[vertex_id]]) {
  float2 p = float2((index == 1) ? 3.0 : -1.0, (index == 2) ? 3.0 : -1.0);
  return { float4(p, 0.0, 1.0), float2((p.x + 1.0) * 0.5, (1.0 - p.y) * 0.5) };
}
fragment float4 sceneFragment(SceneVertex v [[stage_in]], constant SceneUniforms &u [[buffer(0)]]) {
  return float4(atmosphere(u.from, u.to, u.mixing, v.uv, u.size, u.time, u.fromTop, u.fromBottom, u.toTop, u.toBottom), 1.0);
}
"""#
}
