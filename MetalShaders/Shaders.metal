#include "ShaderCommon.h"

// MARK: Compositing

struct LayerU {
    float2 contentSize;
    float2 renderScale;   // output pixels per composition pixel
    float opacity;
    int blend;            // -1 replaces the backdrop (adjustment layers)
    int matrixCount;
    int maskCount;
    int matteMode;        // -1 none, then MatteMode order
    int lightCount;
};
// Composition pixels → layer pixels, including perspective.
struct Mat { float4 x, y, w; };
struct MaskU { float4 rect; float feather, expansion, opacity; int shape, mode, inverted, first, count; };
struct LightU { float4 position; float4 color; };   // position.w: 1 = point light; color.a: falloff distance

static float maskShape(float2 uv, float2 size, constant MaskU &m, constant float2 *points) {
    float2 half_ = max(m.rect.zw * 0.5 + m.expansion, 0), d = uv - m.rect.xy;
    float f = max(m.feather, 0.001);
    if (m.shape == 0) {
        float2 q = (half_ - abs(d)) / f + 0.5;
        return saturate(q.x) * saturate(q.y);
    }
    if (m.shape == 1) {
        float r = length(d / max(half_, 1e-4));
        return saturate((1 - r) * min(half_.x, half_.y) / f + 0.5);
    }
    // Drawn outline: signed distance to a polygon.
    float2 asp = size / min(size.x, size.y), p = d / max(m.rect.zw, 1e-3) * asp;
    float best = 1e9; bool inside = false;
    for (int i = 0, j = m.count - 1; i < m.count; j = i++) {
        float2 a = (points[m.first + i] - 0.5) * asp, b = (points[m.first + j] - 0.5) * asp, e = b - a, w = p - a;
        float2 q = w - e * saturate(dot(w, e) / max(dot(e, e), 1e-9));
        best = min(best, dot(q, q));
        if ((a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) inside = !inside;
    }
    return saturate(((inside ? 1 : -1) * sqrt(best) + m.expansion) / f + 0.5);
}

static float maskValue(float2 uv, float2 size, constant MaskU *m, int n, constant float2 *points) {
    if (n == 0) return 1;
    float out = m[0].mode == 0 ? 0 : 1;
    for (int i = 0; i < n; i++) {
        float v = maskShape(uv, size, m[i], points);
        if (m[i].inverted) v = 1 - v;
        v *= m[i].opacity;
        if (m[i].mode == 0) out = out + v - out * v;
        else if (m[i].mode == 1) out *= 1 - v;
        else out *= v;
    }
    return out;
}

static float3 clipColor(float3 c) {
    float l = luma(c), n = min(c.r, min(c.g, c.b)), x = max(c.r, max(c.g, c.b));
    if (n < 0) c = l + (c - l) * l / max(l - n, 1e-5);
    if (x > 1) c = l + (c - l) * (1 - l) / max(x - l, 1e-5);
    return c;
}
static float3 setLum(float3 c, float l) { return clipColor(c + (l - luma(c))); }
static float3 setSat(float3 c, float s) {
    float mn = min(c.r, min(c.g, c.b)), mx = max(c.r, max(c.g, c.b));
    return mx > mn ? (c - mn) * s / (mx - mn) : float3(0);
}
static float satOf(float3 c) { return max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b)); }

static float3 blendRGB(int mode, float3 b, float3 s) {
    switch (mode) {
        case 1: return b + s;
        case 2: return b + s - b * s;
        case 3: return b * s;
        case 4: return select(1 - 2 * (1 - b) * (1 - s), 2 * b * s, b < 0.5);
        case 5: {   // The W3C compositing definition.
            float3 d = select(sqrt(max(b, 0)), ((16 * b - 12) * b + 4) * b, b <= 0.25);
            return select(b + (2 * s - 1) * (d - b), b - (1 - 2 * s) * b * (1 - b), s <= 0.5);
        }
        case 6: return select(1 - 2 * (1 - b) * (1 - s), 2 * b * s, s < 0.5);
        case 7: return abs(b - s);
        case 8: return min(b, s);
        case 9: return max(b, s);
        case 10: return select(min(b / max(1 - s, 1e-3), 1), float3(0), b <= 0);
        case 11: return select(1 - min((1 - b) / max(s, 1e-3), 1), float3(1), b >= 1);
        case 12: return b + s - 2 * b * s;
        case 13: return max(b - s, 0);
        case 14: return min(b / max(s, 1e-3), 1);
        case 15: return max(b + s - 1, 0);
        case 16: return saturate(b + 2 * s - 1);
        case 17: return select(min(b / max(2 * (1 - s), 1e-3), 1), 1 - min((1 - b) / max(2 * s, 1e-3), 1), s < 0.5);
        case 18: return select(max(b, 2 * s - 1), min(b, 2 * s), s < 0.5);
        case 19: return setLum(setSat(s, satOf(b)), luma(b));
        case 20: return setLum(setSat(b, satOf(s)), luma(b));
        case 21: return setLum(s, luma(b));
        case 22: return setLum(b, luma(s));
        default: return s;
    }
}

kernel void compositeLayer(texture2d<float, access::read> back [[texture(0)]],
                           texture2d<float, access::write> dst [[texture(1)]],
                           texture2d<float, access::sample> layer [[texture(2)]],
                           texture2d<float, access::read> matte [[texture(3)]],
                           constant LayerU &u [[buffer(0)]], constant Mat *m [[buffer(1)]], constant MaskU *masks [[buffer(2)]],
                           constant float2 *points [[buffer(3)]], constant LightU *lights [[buffer(4)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 p = (float2(gid) + 0.5) / u.renderScale;
    float4 s = 0; float2 middle = 0;
    for (int i = 0; i < u.matrixCount; i++) {
        float3 h = float3(p, 1);
        float w = dot(m[i].w.xyz, h);
        if (w <= 1e-7) continue;
        float2 q = float2(dot(m[i].x.xyz, h), dot(m[i].y.xyz, h)) / w;
        // Signed distance to the layer edge in output pixels, for smooth edges.
        float2 perPixel = float2(length(m[i].x.xy - q.x * m[i].w.xy), length(m[i].y.xy - q.y * m[i].w.xy)) / w / u.renderScale;
        float2 e = min(q, u.contentSize - q) / max(perPixel, 1e-6) + 0.5;
        float cover = saturate(e.x) * saturate(e.y);
        if (cover <= 0) continue;
        float2 uv = q / u.contentSize;
        middle = q;
        s += layer.sample(linClamp, uv) * cover * maskValue(uv, u.contentSize, masks, u.maskCount, points);
    }
    s /= max(u.matrixCount, 1);
    if (u.lightCount > 0) {
        float3 light = 0;
        for (int i = 0; i < u.lightCount; i++) {
            if (lights[i].position.w < 0.5) { light += lights[i].color.rgb; continue; }
            float3 d = lights[i].position.xyz - float3(middle, 0); float r = max(length(d), 1e-3), f = lights[i].color.a;
            light += lights[i].color.rgb * abs(d.z) / r * (f > 0 ? 1 / (1 + r * r / (f * f)) : 1);
        }
        s.rgb *= light;
    }
    float4 t = 1; float cut = 1;
    if (u.matteMode >= 0) {
        t = matte.read(gid);
        cut = saturate(u.matteMode < 2 ? t.a : luma(t.rgb));
        if (u.matteMode & 1) cut = 1 - cut;
    }
    float4 b = back.read(gid);
    if (u.blend < 0) {
        float cover = maskValue(p / u.contentSize, u.contentSize, masks, u.maskCount, points) * cut;
        dst.write(mix(b, layer.sample(linClamp, p / u.contentSize), u.opacity * cover), gid);
        return;
    }
    s *= u.opacity * cut;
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

// A part of a picture: `r` is its corner and its size, 0…1.
kernel void cropRegion(texture2d<float, access::sample> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]], constant float4 &r [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    dst.write(src.sample(linClamp, r.xy + uv * r.zw), gid);
}

// SceneKit's picture to the working format: averaged, and gamma-encoded when SceneKit drew linear light.
kernel void object_resolve(texture2d<float, access::sample> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]], constant float &linear [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    float2 o = 0.25 / float2(dst.get_width(), dst.get_height());
    float4 c = (src.sample(linClamp, uv + o) + src.sample(linClamp, uv - o) + src.sample(linClamp, uv + float2(o.x, -o.y)) + src.sample(linClamp, uv + float2(-o.x, o.y))) * 0.25;
    float a = saturate(c.a);
    if (linear > 0.5 && a > 1e-4) {
        float3 v = saturate(c.rgb / a);
        c.rgb = select(1.055 * pow(v, 1 / 2.4) - 0.055, v * 12.92, v < 0.0031308) * a;
    }
    dst.write(float4(min(c.rgb, a), a), gid);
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
    dst.write(addLight(c, leak), gid);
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
    dst.write(addLight(c, f * u.p[0]), gid);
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
    dst.write(src.sample(linMirror, mix(uv, float2(cos(t), sin(t)) * length(d) / a + 0.5, u.p[2])), gid);
}

FX(motionTile) {
    BOUNDS
    float2 a = float2(u.size.x / u.size.y, 1);
    dst.write(src.sample(linMirror, rot2((uv - 0.5) * a, -u.p[3] * M_PI_F / 180) / a * u.p[0] + 0.5 - float2(u.p[1], u.p[2])), gid);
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

// Fallback motion estimation for machines where Vision can't deliver: pyramidal
// Lucas–Kanade, coarse to fine. xy = motion in pixels of this level, z = how well it is determined.
struct FlowU { float hasCoarse; float ratio; float2 pad; };
kernel void lumaLevel(texture2d<float, access::sample> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    float2 o = 0.25 / float2(dst.get_width(), dst.get_height()); float l = 0;
    for (int i = 0; i < 4; i++) l += luma(src.sample(linClamp, uv + o * float2(i & 1 ? 1 : -1, i & 2 ? 1 : -1)).rgb);
    dst.write(float4(float3(l * 0.25), 1), gid);
}
kernel void lkFlow(texture2d<float, access::sample> a [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]], texture2d<float, access::sample> b [[texture(2)]],
                   texture2d<float, access::sample> coarse [[texture(3)]], constant FlowU &u [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    const int r = 3; float2 px = 1 / float2(dst.get_width(), dst.get_height()), f = u.hasCoarse > 0 ? coarse.sample(linClamp, uv).xy * u.ratio : float2(0);
    float3 g[49]; float3 A = 0;
    for (int i = 0; i < 49; i++) {
        float2 o = uv + float2(i % 7 - r, i / 7 - r) * px;
        g[i] = float3((a.sample(linClamp, o + float2(px.x, 0)).x - a.sample(linClamp, o - float2(px.x, 0)).x) * 0.5, (a.sample(linClamp, o + float2(0, px.y)).x - a.sample(linClamp, o - float2(0, px.y)).x) * 0.5, a.sample(linClamp, o).x);
        A += float3(g[i].x * g[i].x, g[i].x * g[i].y, g[i].y * g[i].y);
    }
    // Damping keeps flat areas at the coarse estimate.
    A.xz += 2e-4; float det = A.x * A.z - A.y * A.y;
    for (int k = 0; k < 4; k++) {
        float2 e = 0;
        for (int i = 0; i < 49; i++) e += g[i].xy * (b.sample(linClamp, uv + (float2(i % 7 - r, i / 7 - r) + f) * px).x - g[i].z);
        float2 s = float2(A.z * e.x - A.y * e.y, A.x * e.y - A.y * e.x) / max(det, 1e-9);
        f -= clamp(s, -1.5f, 1.5f);
    }
    float tr = A.x + A.z, small = 0.5 * (tr - sqrt(max(tr * tr - 4 * det, 0.0f)));
    dst.write(float4(f, saturate(small * 40) + 0.02, 1), gid);
}
kernel void flowSmooth(texture2d<float, access::sample> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]], texture2d<float, access::sample> guide [[texture(2)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    float2 px = 1 / float2(dst.get_width(), dst.get_height()); float l = guide.sample(linClamp, uv).x; float3 s = 0; float w = 0;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        float2 q = uv + float2(x, y) * px; float4 f = src.sample(linClamp, q); float d = guide.sample(linClamp, q).x - l, k = f.z * exp(-d * d * 60);
        s += f.xyz * k; w += k;
    }
    dst.write(float4(s / max(w, 1e-5), 1), gid);
}

// MARK: Particles

struct ParticleU { float2 view; float2 pad; int sprite; int pad2; };
struct ParticleI { float x, y, size, rotation, stretch, r, g, b, a; };
struct ParticleV { float4 pos [[position]]; float2 q; float4 color; float seed; };
vertex ParticleV particleVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant ParticleI *in [[buffer(0)]], constant ParticleU &u [[buffer(1)]]) {
    ParticleI p = in[iid]; float2 q = float2(vid & 1 ? 1 : -1, vid & 2 ? 1 : -1);
    float half_ = max(p.size, 0.6f) * 0.5; float2 o = float2(q.x * (half_ + p.stretch * 0.5) - p.stretch * 0.5, q.y * half_);
    float2 c = (rot2(o, p.rotation) + float2(p.x, p.y)) / u.view * 2;
    ParticleV v; v.pos = float4(c.x, -c.y, 0, 1); v.q = q; v.color = float4(p.r, p.g, p.b, p.a); v.seed = float(iid % 97);
    return v;
}
fragment float4 particleFragment(ParticleV in [[stage_in]], constant ParticleU &u [[buffer(1)]]) {
    float r = length(in.q), a = 0;
    switch (u.sprite) {
        case 0: a = exp(-r * r * 5) * smoothstep(1.0, 0.7, r) * 1.3; break;                                  // glow
        case 1: a = smoothstep(1.0, 0.85, r); break;                                                          // disc
        case 2: a = exp(-in.q.y * in.q.y * 4) * smoothstep(1.0, 0.6, abs(in.q.x)) * (0.5 + 0.5 * in.q.x * 0.9 + 0.05); break; // streak
        case 3: { float t = atan2(in.q.y, in.q.x), k = pow(abs(cos(t * 3)), 8.0); a = max(smoothstep(0.35, 0.1, r), smoothstep(1.0, 0.8, r) * k * 0.9); break; } // flake
        case 4: a = smoothstep(1.0, 0.0, r) * (0.35 + 0.9 * fbm(in.q * 1.8 + in.seed * 7.3, 4)); break;       // smoke
        default: a = saturate(exp(-abs(in.q.x * in.q.y) * 60) * (1 - r) * 1.4 + exp(-r * r * 30)); break;     // star
    }
    a = saturate(a * in.color.a);
    return float4(in.color.rgb * a, a);
}
