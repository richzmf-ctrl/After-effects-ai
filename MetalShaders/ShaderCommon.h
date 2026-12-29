#ifndef ShaderCommon_h
#define ShaderCommon_h
#include <metal_stdlib>
using namespace metal;

// All working textures are premultiplied, gamma-encoded Rec.709.
// Effect kernels are named fx_<EffectCatalog id>; p[] follows the catalog's
// parameter order, with lengths already converted to texture pixels.

struct FXU { float time; float scale; float2 size; float p[16]; };

constexpr sampler linClamp(filter::linear, address::clamp_to_edge);
constexpr sampler linMirror(filter::linear, address::mirrored_repeat);
constexpr sampler linZero(filter::linear, address::clamp_to_zero);

#define FX(name) kernel void fx_##name(texture2d<float, access::sample> src [[texture(0)]], \
    texture2d<float, access::write> dst [[texture(1)]], constant FXU &u [[buffer(0)]], uint2 gid [[thread_position_in_grid]])
// The same with a second picture: a blurred copy, a motion field, …
#define FX2(name) kernel void fx_##name(texture2d<float, access::sample> src [[texture(0)]], \
    texture2d<float, access::write> dst [[texture(1)]], texture2d<float, access::sample> aux [[texture(2)]], \
    constant FXU &u [[buffer(0)]], uint2 gid [[thread_position_in_grid]])
#define BOUNDS if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return; \
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
#define ASPECT float2 asp = float2(u.size.x / u.size.y, 1);

static inline float3 unpremul(float4 c) { return c.a > 1e-4 ? c.rgb / c.a : float3(0); }
static inline float luma(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
static inline float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
static inline float noise1(float x, float seed) {
    float i = floor(x), f = fract(x); f = f * f * (3 - 2 * f);
    return mix(hash(float2(i, seed)), hash(float2(i + 1, seed)), f) * 2 - 1;
}
// 0…1 value noise.
static inline float vnoise(float2 p) {
    float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), f.x), f.y);
}
static inline float fbm(float2 p, int n) {
    float s = 0, a = 0.5, w = 0;
    for (int i = 0; i < n; i++) { s += a * vnoise(p); w += a; a *= 0.5; p = p * 2.03 + 17.1; }
    return s / w;
}
static inline float2 rot2(float2 d, float a) { return float2(d.x * cos(a) - d.y * sin(a), d.x * sin(a) + d.y * cos(a)); }
static inline float3 hsv(float h, float s, float v) {
    float3 k = abs(fract(h + float3(0, 2.0 / 3, 1.0 / 3)) * 6 - 3) - 1;
    return v * mix(float3(1), saturate(k), s);
}
static inline float3 toHSL(float3 c) {
    float mx = max(c.r, max(c.g, c.b)), mn = min(c.r, min(c.g, c.b)), d = mx - mn, l = (mx + mn) * 0.5, h = 0;
    if (d > 1e-5) {
        if (mx == c.r) h = (c.g - c.b) / d; else if (mx == c.g) h = (c.b - c.r) / d + 2; else h = (c.r - c.g) / d + 4;
        h = fract(h / 6 + 1);
    }
    return float3(h, d < 1e-5 ? 0.0 : saturate(d / max(1 - abs(2 * l - 1), 1e-4)), l);
}
static inline float3 fromHSL(float3 c) {
    float3 k = saturate(abs(fract(c.x + float3(0, 2.0 / 3, 1.0 / 3)) * 6 - 3) - 1);
    return c.z + c.y * (k - 0.5) * (1 - abs(2 * c.z - 1));
}
// Adds light to a premultiplied pixel like a screen, never past its coverage.
static inline float4 addLight(float4 c, float3 l) { return float4(c.a - (c.a - c.rgb) * (1 - saturate(l)), c.a); }
#endif
