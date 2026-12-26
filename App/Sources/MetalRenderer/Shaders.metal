#include <metal_stdlib>
using namespace metal;

// All working textures are premultiplied, gamma-encoded Rec.709.
// Effect kernels are named fx_<EffectCatalog id>; p[] follows the catalog's
// parameter order, with lengths already converted to texture pixels.

struct FXU { float time; float scale; float2 size; float p[16]; };

constexpr sampler linClamp(filter::linear, address::clamp_to_edge);
constexpr sampler linMirror(filter::linear, address::mirrored_repeat);

#define FX(name) kernel void fx_##name(texture2d<float, access::sample> src [[texture(0)]], \
    texture2d<float, access::write> dst [[texture(1)]], constant FXU &u [[buffer(0)]], uint2 gid [[thread_position_in_grid]])
#define BOUNDS if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return; \
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());

static float3 unpremul(float4 c) { return c.a > 1e-4 ? c.rgb / c.a : float3(0); }
static float luma(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
static float noise1(float x, float seed) {
    float i = floor(x), f = fract(x); f = f * f * (3 - 2 * f);
    return mix(hash(float2(i, seed)), hash(float2(i + 1, seed)), f) * 2 - 1;
}
static float3 hsv(float h, float s, float v) {
    float3 k = abs(fract(h + float3(0, 2.0 / 3, 1.0 / 3)) * 6 - 3) - 1;
    return v * mix(float3(1), saturate(k), s);
}

// MARK: Compositing

struct LayerU {
    float2 contentSize;
    float2 renderScale;   // output pixels per composition pixel
    float opacity;
    int blend;            // -1 replaces the backdrop (adjustment layers)
    int matrixCount;
    int maskCount;
    int matteMode;        // -1 none, then MatteMode order
    int pad;
};
struct Mat { float4 abcd; float2 t; float2 pad; };
struct MaskU { float4 rect; float feather; int shape; int inverted; int pad; };

static float maskValue(float2 uv, float2 size, constant MaskU *m, int n) {
    float out = 1;
    for (int i = 0; i < n; i++) {
        float2 half_ = m[i].rect.zw * 0.5, d = uv - m[i].rect.xy;
        float f = max(m[i].feather, 0.001), v;
        if (m[i].shape == 0) {
            float2 q = (half_ - abs(d)) / f + 0.5;
            v = saturate(q.x) * saturate(q.y);
        } else {
            float r = length(d / max(half_, 1e-4));
            v = saturate((1 - r) * min(half_.x, half_.y) / f + 0.5);
        }
        out *= m[i].inverted ? 1 - v : v;
    }
    return out;
}

static float3 blendRGB(int mode, float3 b, float3 s) {
    switch (mode) {
        case 1: return b + s;
        case 2: return b + s - b * s;
        case 3: return b * s;
        case 4: return select(1 - 2 * (1 - b) * (1 - s), 2 * b * s, b < 0.5);
        case 5: return (1 - 2 * s) * b * b + 2 * s * b;
        case 6: return select(1 - 2 * (1 - b) * (1 - s), 2 * b * s, s < 0.5);
        case 7: return abs(b - s);
        case 8: return min(b, s);
        case 9: return max(b, s);
        case 10: return select(min(b / max(1 - s, 1e-3), 1), float3(0), b <= 0);
        case 11: return select(1 - min((1 - b) / max(s, 1e-3), 1), float3(1), b >= 1);
        default: return s;
    }
}

kernel void compositeLayer(texture2d<float, access::read> back [[texture(0)]],
                           texture2d<float, access::write> dst [[texture(1)]],
                           texture2d<float, access::sample> layer [[texture(2)]],
                           texture2d<float, access::read> matte [[texture(3)]],
                           constant LayerU &u [[buffer(0)]], constant Mat *m [[buffer(1)]], constant MaskU *masks [[buffer(2)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 p = (float2(gid) + 0.5) / u.renderScale;
    float4 s = 0;
    for (int i = 0; i < u.matrixCount; i++) {
        float4 k = m[i].abcd;
        float2 q = float2(k.x * p.x + k.z * p.y, k.y * p.x + k.w * p.y) + m[i].t;
        // Signed distance to the layer edge in output pixels, for smooth edges.
        float2 perPixel = float2(length(k.xz), length(k.yw)) / u.renderScale;
        float2 e = min(q, u.contentSize - q) / max(perPixel, 1e-6) + 0.5;
        float cover = saturate(e.x) * saturate(e.y);
        if (cover <= 0) continue;
        float2 uv = q / u.contentSize;
        s += layer.sample(linClamp, uv) * cover * maskValue(uv, u.contentSize, masks, u.maskCount);
    }
    s /= max(u.matrixCount, 1);
    if (u.matteMode >= 0) {
        float4 t = matte.read(gid);
        float v = u.matteMode < 2 ? t.a : luma(t.rgb);
        s *= (u.matteMode & 1) ? 1 - saturate(v) : saturate(v);
    }
    float4 b = back.read(gid);
    if (u.blend < 0) {
        // Premultiplied s already carries mask and matte weights in its alpha.
        float w = u.opacity * (s.a > 0 || b.a > 0 ? 1 : 0);
        float cover = maskValue(p / u.contentSize, u.contentSize, masks, u.maskCount);
        if (u.matteMode >= 0) { float4 t = matte.read(gid); float v = saturate(u.matteMode < 2 ? t.a : luma(t.rgb)); cover *= (u.matteMode & 1) ? 1 - v : v; }
        dst.write(mix(b, layer.sample(linClamp, p / u.contentSize), w * cover), gid);
        return;
    }
    s *= u.opacity;
    if (s.a <= 0) { dst.write(b, gid); return; }
    float3 cs = unpremul(s), cb = unpremul(b);
    float3 mixed = u.blend == 0 ? cs : mix(cs, blendRGB(u.blend, cb, cs), b.a);
    dst.write(float4(mixed * s.a + b.rgb * (1 - s.a), s.a + b.a * (1 - s.a)), gid);
}

kernel void clearTo(texture2d<float, access::write> dst [[texture(0)]], constant float4 &c [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x < dst.get_width() && gid.y < dst.get_height()) dst.write(c, gid);
}

// Resizes; averages four taps so halving is a proper box filter.
kernel void resample(texture2d<float, access::sample> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    float2 o = 0.25 / float2(dst.get_width(), dst.get_height());
    float4 c = src.sample(linClamp, uv + o) + src.sample(linClamp, uv - o) + src.sample(linClamp, uv + float2(o.x, -o.y)) + src.sample(linClamp, uv + float2(-o.x, o.y));
    dst.write(c * 0.25, gid);
}

// 8-bit output with a little ordered noise to hide banding.
kernel void finish(texture2d<float, access::read> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float4 c = src.read(gid);
    float d = (hash(float2(gid) * 0.37) - 0.5) / 255;
    float a = saturate(c.a);
    dst.write(float4(clamp(c.rgb + (a > 0 ? d : 0), 0, a), a), gid);
}

kernel void difference(texture2d<float, access::sample> a [[texture(0)]], texture2d<float, access::sample> b [[texture(1)]],
                       texture2d<float, access::write> dst [[texture(2)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    float3 d = abs(a.sample(linClamp, uv).rgb - b.sample(linClamp, uv).rgb);
    float v = saturate(luma(d) * 2);
    dst.write(float4(saturate(float3(v * 2, 1 - abs(v * 2 - 1), 1 - v * 2)) * smoothstep(0.02, 0.15, v), 1), gid);
}

struct BlitOut { float4 pos [[position]]; float2 uv; };
vertex BlitOut blitVertex(uint id [[vertex_id]], constant float2 &fit [[buffer(0)]]) {
    float2 q = float2((id << 1) & 2, id & 2);
    BlitOut o;
    o.pos = float4((q * 2 - 1) * float2(1, -1), 0, 1);
    o.uv = (q - 0.5) / fit + 0.5;
    return o;
}
fragment float4 blitFragment(BlitOut in [[stage_in]], texture2d<float> t [[texture(0)]]) {
    if (any(in.uv < 0) || any(in.uv > 1)) return float4(0.055, 0.055, 0.07, 1);
    float4 c = t.sample(linClamp, in.uv);
    // Checkerboard behind transparency.
    float2 k = floor(in.pos.xy / 16);
    float g = fmod(k.x + k.y, 2) < 1 ? 0.16 : 0.22;
    return float4(c.rgb + g * (1 - c.a), 1);
}

// MARK: Blur helpers

struct BlurU { float2 dir; float sigma; float pad; };
kernel void blur1D(texture2d<float, access::sample> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]],
                   constant BlurU &u [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    int r = min(24, int(ceil(u.sigma * 2.5)));
    float4 c = src.sample(linClamp, uv);
    float w = 1;
    for (int i = 1; i <= r; i++) {
        float g = exp(-0.5 * float(i * i) / max(u.sigma * u.sigma, 1e-4));
        c += g * (src.sample(linClamp, uv + u.dir * i) + src.sample(linClamp, uv - u.dir * i));
        w += 2 * g;
    }
    dst.write(c / w, gid);
}

// p: threshold
kernel void glowThreshold(texture2d<float, access::sample> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]],
                          constant float &threshold [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    float4 c = src.sample(linClamp, uv);
    float3 l = pow(max(unpremul(c), 0), 2.2);
    float b = max(l.r, max(l.g, l.b)), t = pow(threshold, 2.2), knee = max(t * 0.5, 0.02);
    dst.write(float4(l * smoothstep(t - knee, t + knee, b) * c.a, 1), gid);
}

// p: intensity threshold radius falloff tint
kernel void glowCombine(texture2d<float, access::sample> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]],
                        texture2d<float, access::sample> g0 [[texture(2)]], texture2d<float, access::sample> g1 [[texture(3)]],
                        texture2d<float, access::sample> g2 [[texture(4)]], constant FXU &u [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    float4 c = src.sample(linClamp, uv);
    float f = u.p[3];
    float3 w = float3(1, mix(0.3, 1.0, 1 - f), mix(0.1, 1.0, 1 - f)); w /= w.x + w.y + w.z;
    float3 g = g0.sample(linClamp, uv).rgb * w.x + g1.sample(linClamp, uv).rgb * w.y + g2.sample(linClamp, uv).rgb * w.z;
    g *= u.p[0] * float3(u.p[4], u.p[5], u.p[6]);
    // Added in linear light, then encoded.
    float3 o = pow(pow(max(c.rgb, 0), 2.2) + g, 1 / 2.2);
    // Glow outside the subject brings its own coverage.
    dst.write(float4(o, saturate(max(c.a, max(o.r, max(o.g, o.b))))), gid);
}

// MARK: Effects

FX(edgeGlow) {
    BOUNDS
    float2 d = u.p[1] / u.size;
    #define L(x, y) luma(src.sample(linClamp, uv + d * float2(x, y)).rgb)
    float gx = L(1, -1) + 2 * L(1, 0) + L(1, 1) - L(-1, -1) - 2 * L(-1, 0) - L(-1, 1);
    float gy = L(-1, 1) + 2 * L(0, 1) + L(1, 1) - L(-1, -1) - 2 * L(0, -1) - L(1, -1);
    #undef L
    float4 c = src.sample(linClamp, uv);
    float e = smoothstep(0.15, 1.2, length(float2(gx, gy))) * u.p[0];
    dst.write(float4(c.rgb + e * float3(u.p[2], u.p[3], u.p[4]) * max(c.a, 0.0), c.a), gid);
}

FX(lightLeak) {
    BOUNDS
    float4 c = src.sample(linClamp, uv);
    float t = u.time * 0.4, x = uv.x + 0.12 * sin(uv.y * 3 + t) + 0.05 * sin(uv.y * 9 - t * 2);
    float a = exp(-pow((x - u.p[1]) / 0.18, 2.0)) * u.p[0], b = exp(-pow((x - u.p[1] - 0.12) / 0.08, 2.0)) * u.p[0] * 0.7;
    float3 leak = a * hsv(u.p[2], 0.85, 1) + b * hsv(u.p[2] + 0.08, 0.6, 1);
    dst.write(float4(c.a - (c.a - c.rgb) * (1 - saturate(leak)), c.a), gid);
}

FX(lensFlare) {
    BOUNDS
    float4 c = src.sample(linClamp, uv);
    float asp = u.size.x / u.size.y;
    float2 L = float2(u.p[1], u.p[2]), d = (uv - L) * float2(asp, 1);
    float r = length(d);
    float3 f = float3(1, 0.93, 0.85) * (0.02 / (r * r * 14 + 0.02)) + float3(0.5, 0.6, 1) * 0.25 * exp(-abs(r - 0.18) * 60);
    f += float3(0.35, 0.55, 1) * u.p[3] * exp(-abs(d.y) * 130) * exp(-abs(d.x) * 2.2);
    for (int i = 1; i <= 5; i++) {
        float2 g = mix(L, 1 - L, 0.25 * i + 0.1), q = (uv - g) * float2(asp, 1);
        float s = 0.02 + 0.018 * i;
        f += u.p[4] * hsv(0.13 * i + 0.45, 0.6, 1) * 0.13 * smoothstep(s, s * 0.8, length(q));
    }
    f *= u.p[0];
    dst.write(float4(c.a - (c.a - c.rgb) * (1 - saturate(f)), c.a), gid);
}

FX(directionalBlur) {
    BOUNDS
    float a = u.p[1] * M_PI_F / 180;
    float2 d = float2(cos(a), sin(a)) * u.p[0] / u.size;
    int n = clamp(int(u.p[0] / 2), 1, 48);
    float4 c = 0;
    for (int i = 0; i <= n; i++) c += src.sample(linMirror, uv + d * (float(i) / n - 0.5));
    dst.write(c / (n + 1), gid);
}

FX(zoomBlur) {
    BOUNDS
    float2 o = float2(u.p[1], u.p[2]);
    float4 c = 0; float w = 0, j = hash(float2(gid)) - 0.5;
    for (int i = 0; i < 32; i++) {
        float t = (i + 0.5 + j) / 32, k = 1 - abs(t - 0.5);
        c += src.sample(linMirror, o + (uv - o) * (1 - u.p[0] * (t - 0.5))) * k; w += k;
    }
    dst.write(c / w, gid);
}

FX(spinBlur) {
    BOUNDS
    float2 a = float2(u.size.x / u.size.y, 1), d = (uv - 0.5) * a;
    float4 c = 0;
    for (int i = 0; i < 32; i++) {
        float t = (float(i) / 31 - 0.5) * u.p[0] * M_PI_F / 180;
        c += src.sample(linMirror, float2(d.x * cos(t) - d.y * sin(t), d.x * sin(t) + d.y * cos(t)) / a + 0.5);
    }
    dst.write(c / 32, gid);
}

FX(rgbSplit) {
    BOUNDS
    float a = u.p[1] * M_PI_F / 180;
    float2 d = float2(cos(a), sin(a)) * u.p[0] / u.size;
    float4 r = src.sample(linClamp, uv - d), g = src.sample(linClamp, uv), b = src.sample(linClamp, uv + d);
    dst.write(float4(r.r, g.g, b.b, max(g.a, max(r.a, b.a))), gid);
}

FX(chromaticAberration) {
    BOUNDS
    float2 d = uv - 0.5; float k = u.p[0] * dot(d, d) * 4;
    float4 r = src.sample(linClamp, uv - d * k), g = src.sample(linClamp, uv), b = src.sample(linClamp, uv + d * k);
    dst.write(float4(r.r, g.g, b.b, max(g.a, max(r.a, b.a))), gid);
}

FX(lensDistortion) {
    BOUNDS
    float2 a = float2(u.size.x / u.size.y, 1), d = (uv - 0.5) * a;
    float k = u.p[0], r2 = dot(d, d), corner = dot(a, a) * 0.25;
    // Normalised so barrel distortion never exposes the frame's edge.
    float f = (1 + k * r2) / (k > 0 ? 1 + k * corner : 1);
    dst.write(src.sample(linMirror, d * f / a + 0.5), gid);
}

FX(shake) {
    BOUNDS
    float t = u.time * u.p[1], s = u.p[3];
    float2 o = float2(noise1(t, s) + 0.4 * noise1(t * 2.3, s + 3), noise1(t, s + 7) + 0.4 * noise1(t * 2.1, s + 11)) * u.p[0] / u.size;
    float r = noise1(t * 0.9, s + 17) * u.p[2] * M_PI_F / 180;
    float2 a = float2(u.size.x / u.size.y, 1), d = (uv - 0.5) * a;
    d = float2(d.x * cos(r) - d.y * sin(r), d.x * sin(r) + d.y * cos(r));
    dst.write(src.sample(linMirror, d / a + 0.5 - o), gid);
}

FX(glitch) {
    BOUNDS
    float amt = u.p[0], step_ = floor(u.time * max(u.p[2], 0.01));
    float row = floor(uv.y * u.size.y / max(u.p[1], 1.0f)), h = hash(float2(row, step_)), h2 = hash(float2(row * 3.1, step_ + 9));
    float x = h > 1 - amt * 0.6 ? (h2 - 0.5) * 0.25 * amt : 0;
    float2 q = uv + float2(x, 0);
    float s = 0.012 * amt * (hash(float2(step_, 4)) > 0.4 ? 1 : 0.2);
    float4 r = src.sample(linMirror, q - float2(s, 0)), g = src.sample(linMirror, q), b = src.sample(linMirror, q + float2(s, 0));
    float line = 1 - 0.15 * amt * (fmod(float(gid.y), 4) < 2 ? 1 : 0);
    dst.write(float4(float3(r.r, g.g, b.b) * line, max(g.a, max(r.a, b.a))), gid);
}

FX(kaleidoscope) {
    BOUNDS
    float2 a = float2(u.size.x / u.size.y, 1), d = (uv - 0.5) * a;
    float n = max(2.0, floor(u.p[0])), seg = 2 * M_PI_F / n, t = atan2(d.y, d.x) + u.p[1] * M_PI_F / 180;
    t = abs(t - seg * floor(t / seg) - seg * 0.5);
    dst.write(src.sample(linMirror, float2(cos(t), sin(t)) * length(d) / a + 0.5), gid);
}

FX(motionTile) {
    BOUNDS
    dst.write(src.sample(linMirror, (uv - 0.5) * u.p[0] + 0.5 - float2(u.p[1], u.p[2])), gid);
}

FX(exposureFlash) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float a = u.p[0];
    float3 o = a >= 0 ? mix(c.rgb * (1 + a), float3(c.a), a * a) : c.rgb * (1 + a);
    dst.write(float4(min(o, c.a), c.a), gid);
}

FX(flicker) {
    BOUNDS
    float4 c = src.sample(linClamp, uv);
    dst.write(float4(c.rgb * (1 + u.p[0] * noise1(u.time * u.p[1], 2)), c.a), gid);
}

FX(colorGrade) {
    BOUNDS
    float4 s = src.sample(linClamp, uv);
    float3 c = unpremul(s), src0 = c;
    // Exposure in linear light.
    c = pow(pow(max(c, 0), 2.2) * exp2(u.p[0]), 1 / 2.2);
    c *= float3(1 + 0.22 * u.p[4] + 0.1 * u.p[5], 1 - 0.12 * u.p[5], 1 - 0.22 * u.p[4] + 0.1 * u.p[5]);
    float l = saturate(luma(c));
    c += c * (1 - c) * (u.p[6] * smoothstep(0.35, 1.0, l) + u.p[7] * (1 - smoothstep(0.0, 0.6, l))) * 1.4;
    c = c * (1 + 0.25 * u.p[8]) + 0.15 * u.p[9] * pow(1 - saturate(c), 3);
    c = u.p[1] >= 0 ? mix(c, smoothstep(0.0, 1.0, saturate(c)), u.p[1]) + max(c - 1, 0) : mix(c, float3(0.5), -u.p[1] * 0.7);
    if (u.p[10] != 0) {
        // Rotation about the grey axis.
        float a = u.p[10] * M_PI_F / 180; float3 k = float3(0.57735);
        c = c * cos(a) + cross(k, c) * sin(a) + k * dot(k, c) * (1 - cos(a));
    }
    l = luma(c);
    float mx = max(c.r, max(c.g, c.b)), sat = mx > 1e-3 ? (mx - min(c.r, min(c.g, c.b))) / mx : 0;
    c = mix(float3(l), c, max(0.0, 1 + u.p[2] + u.p[3] * (1 - saturate(sat))));
    if (u.p[11] > 0) {
        // Skin sits in a narrow band where red > green > blue.
        float hueish = saturate((src0.r - src0.g) * 8) * saturate((src0.g - src0.b) * 8 + 0.4) * saturate((src0.r - src0.b) * 5);
        c = mix(c, src0, hueish * u.p[11] * 0.8);
    }
    dst.write(float4(max(c, 0) * s.a, s.a), gid);
}

FX(colorWheels) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = unpremul(s);
    c = c * float3(u.p[6], u.p[7], u.p[8]) + float3(u.p[0], u.p[1], u.p[2]) * (1 - c);
    c = pow(max(c, 0), 1 / max(float3(u.p[3], u.p[4], u.p[5]), 0.05));
    dst.write(float4(c * s.a, s.a), gid);
}

FX(colorMatch) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = unpremul(s);
    float3 o = c * float3(u.p[0], u.p[1], u.p[2]) + float3(u.p[3], u.p[4], u.p[5]);
    o = mix(float3(luma(o)), o, u.p[6]);
    dst.write(float4(saturate(mix(c, o, u.p[7])) * s.a, s.a), gid);
}

FX(splitTone) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = unpremul(s);
    float l = saturate(luma(c)), k = smoothstep(0.0, 1.0, saturate(l + u.p[3] * 0.5));
    float3 tone = mix(hsv(u.p[0], 1, 1), hsv(u.p[1], 1, 1), k), t2 = tone - luma(tone) + l;
    dst.write(float4(max(mix(c, mix(c, t2, 0.6), u.p[2]), 0) * s.a, s.a), gid);
}

FX(vignette) {
    BOUNDS
    float4 c = src.sample(linClamp, uv);
    float r = length((uv - 0.5) * 2) / 1.414;
    dst.write(float4(c.rgb * (1 - u.p[0] * smoothstep(u.p[1], u.p[1] + max(u.p[2], 0.01), r)), c.a), gid);
}

FX(filmGrain) {
    BOUNDS
    float4 c = src.sample(linClamp, uv);
    float2 q = floor(float2(gid) / max(u.p[1], 1.0f)); float t = floor(u.time * 24);
    float n = hash(q + t * 7.13) + hash(q * 1.7 + t * 3.71) - 1;
    float l = luma(unpremul(c));
    dst.write(float4(max(c.rgb + n * u.p[0] * (1 - 0.6 * l) * c.a, 0), c.a), gid);
}

FX(sharpen) {
    BOUNDS
    float2 d = u.p[1] / u.size; float4 c = src.sample(linClamp, uv);
    float4 b = (src.sample(linClamp, uv + float2(d.x, 0)) + src.sample(linClamp, uv - float2(d.x, 0)) + src.sample(linClamp, uv + float2(0, d.y)) + src.sample(linClamp, uv - float2(0, d.y))) * 0.25;
    // Limited so strong edges don't ring.
    dst.write(float4(clamp(c.rgb + clamp((c.rgb - b.rgb) * u.p[0], -0.25, 0.25), 0, max(c.a, 0.0)), c.a), gid);
}

FX(pixelate) {
    BOUNDS
    float2 b = max(u.p[0], 1.0) / u.size;
    dst.write(src.sample(linClamp, (floor(uv / b) + 0.5) * b), gid);
}

FX(posterize) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float n = max(2.0, floor(u.p[0])) - 1;
    dst.write(float4(floor(unpremul(s) * n + 0.5) / n * s.a, s.a), gid);
}

FX(invert) {
    BOUNDS
    float4 c = src.sample(linClamp, uv);
    dst.write(float4(mix(c.rgb, c.a - c.rgb, u.p[0]), c.a), gid);
}

// Upscales the small blurred texture back to full size.
FX(gaussianBlur) { BOUNDS dst.write(src.sample(linClamp, uv), gid); }
// Dispatched through glowThreshold / blur1D / glowCombine; this pass is the no-op fallback.
FX(glow) { BOUNDS dst.write(src.sample(linClamp, uv), gid); }

// MARK: MotionFlow

struct WarpU { float t; float sign; float2 pad; };
kernel void frameBlend(texture2d<float, access::sample> a [[texture(0)]], texture2d<float, access::sample> b [[texture(1)]],
                       texture2d<float, access::write> dst [[texture(2)]], constant WarpU &u [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    dst.write(mix(a.sample(linClamp, uv), b.sample(linClamp, uv), u.t), gid);
}

// Bidirectional warp with a forward/backward consistency test. `ab` is in
// pixels of the flow map, pointing from a to b.
kernel void flowWarp(texture2d<float, access::sample> a [[texture(0)]], texture2d<float, access::sample> b [[texture(1)]],
                     texture2d<float, access::write> dst [[texture(2)]], texture2d<float, access::sample> ab [[texture(3)]],
                     texture2d<float, access::sample> ba [[texture(4)]], constant WarpU &u [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    constexpr sampler s(filter::nearest, address::clamp_to_edge);
    float2 px = 1 / float2(ab.get_width(), ab.get_height()) * u.sign;
    // One fixed-point step locates the vectors that pass through this pixel.
    float2 f = ab.sample(s, uv).xy * px, g = ba.sample(s, uv).xy * px;
    f = ab.sample(s, uv - u.t * f).xy * px;
    g = ba.sample(s, uv - (1 - u.t) * g).xy * px;
    float2 pa = uv - u.t * f, pb = uv - (1 - u.t) * g;
    float4 ca = a.sample(linClamp, pa), cb = b.sample(linClamp, pb);
    float size = max(length(f), length(g));
    float ea = length(f + ba.sample(s, pa + f).xy * px), eb = length(g + ab.sample(s, pb + g).xy * px);
    float tol = 0.004 + 0.15 * size;
    float wa = (1 - u.t) * exp(-ea / tol) + 1e-4, wb = u.t * exp(-eb / tol) + 1e-4;
    float4 warped = (ca * wa + cb * wb) / (wa + wb);
    // Where neither direction is trustworthy, cross-fade instead of tearing.
    float trust = saturate(max(exp(-ea / tol), exp(-eb / tol)) * 2.5);
    float4 plain = mix(a.sample(linClamp, uv), b.sample(linClamp, uv), u.t);
    dst.write(mix(plain, warped, trust), gid);
}
