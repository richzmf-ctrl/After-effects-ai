#include "ShaderCommon.h"

// MARK: SapphireFX — distortion

FX(ripple) {
    BOUNDS ASPECT
    float2 o = float2(u.p[4], u.p[5]), d = (uv - o) * asp; float r = length(d);
    float w = sin((r * u.size.y / max(u.p[1], 1.0f) - u.time * u.p[2]) * 2 * M_PI_F) * u.p[0] / u.size.y * exp(-r * u.p[3] * 4);
    dst.write(src.sample(linMirror, uv + (r > 1e-4 ? d / r : float2(0)) * w / asp), gid);
}

FX(waveWarp) {
    BOUNDS
    float a = u.p[3] * M_PI_F / 180; float2 dir = float2(cos(a), sin(a)), q = uv * u.size;
    float w = sin((dot(q, dir) / max(u.p[1], 1.0f) - u.time * u.p[2]) * 2 * M_PI_F) * u.p[0];
    dst.write(src.sample(linMirror, uv + float2(-dir.y, dir.x) * w / u.size), gid);
}

FX(swirl) {
    BOUNDS ASPECT
    float2 o = float2(u.p[2], u.p[3]), d = (uv - o) * asp; float k = saturate(1 - length(d) / max(u.p[1], 0.01f));
    dst.write(src.sample(linMirror, o + rot2(d, u.p[0] * M_PI_F / 180 * k * k) / asp), gid);
}

FX(vortex) {
    BOUNDS ASPECT
    float2 o = float2(u.p[3], u.p[4]), d = (uv - o) * asp; float r = length(d), k = exp(-r * 3);
    d = rot2(d, (u.p[0] * M_PI_F / 180 + u.time * u.p[2]) * k) * (1 + u.p[1] * k * 3);
    dst.write(src.sample(linMirror, o + d / asp), gid);
}

FX(bulge) {
    BOUNDS ASPECT
    float2 o = float2(u.p[2], u.p[3]), d = (uv - o) * asp; float r = length(d) / max(u.p[1], 0.01f), a = u.p[0];
    float f = r < 1 ? mix(1.0, a > 0 ? pow(r, a) : 1 / pow(max(r, 1e-3), -a * 0.5), smoothstep(1.0, 0.0, r * r)) : 1;
    dst.write(src.sample(linMirror, o + d * clamp(f, 0.0f, 4.0f) / asp), gid);
}

FX(mirror) {
    BOUNDS ASPECT
    float a = u.p[0] * M_PI_F / 180; float2 n = float2(cos(a), sin(a)), d = (uv - 0.5) * asp;
    float s = dot(d, n) - u.p[1];
    if (s > 0) d -= 2 * s * n;
    dst.write(src.sample(linMirror, d / asp + 0.5), gid);
}

FX(turbulentDisplace) {
    BOUNDS
    float2 q = uv * u.size / max(u.p[1], 2.0f); float t = u.time * u.p[2]; int n = clamp(int(u.p[3]), 1, 6);
    float2 o = float2(fbm(q + float2(t, 0), n), fbm(q + float2(31.7, 5.3 - t), n)) - 0.5;
    dst.write(src.sample(linMirror, uv + o * 2 * u.p[0] / u.size), gid);
}

FX(polar) {
    BOUNDS ASPECT
    float2 d = (uv - 0.5) * asp;
    float2 q = float2(atan2(d.x, d.y) / (2 * M_PI_F) + 0.5, length(d) * 2);
    dst.write(src.sample(linMirror, mix(uv, q, u.p[0])), gid);
}

FX(prism) {
    BOUNDS ASPECT
    float n = max(3.0, floor(u.p[1])), a = 2 * M_PI_F / n, t = u.p[2] * M_PI_F / 180;
    float4 c = src.sample(linClamp, uv) * 1.2; float w = 1.2;
    float r = length((uv - 0.5) * asp), k = smoothstep(u.p[3], u.p[3] + 0.35, r);
    for (int i = 0; i < int(n); i++) {
        float2 o = float2(cos(t + a * i), sin(t + a * i)) * u.p[0] / asp;
        float4 s = src.sample(linMirror, uv + o);
        c += s * k; w += k;
    }
    dst.write(c / w, gid);
}

FX(lumaDisplace) {
    BOUNDS
    float a = u.p[1] * M_PI_F / 180; float l = luma(src.sample(linClamp, uv).rgb) - 0.5;
    dst.write(src.sample(linMirror, uv + float2(cos(a), sin(a)) * l * 2 * u.p[0] / u.size), gid);
}

// MARK: SapphireFX — blur and light

// Expects a lightly pre-blurred source, so sparse taps don't show.
FX(lensBlur) {
    BOUNDS
    float4 c = 0; float w = 0;
    for (int i = 0; i < 80; i++) {
        float r = sqrt((i + 0.5) / 80) * u.p[0], a = i * 2.399963;
        float4 s = src.sample(linClamp, uv + float2(cos(a), sin(a)) * r / u.size);
        float b = 1 + u.p[1] * 10 * pow(saturate(max(s.r, max(s.g, s.b))), 6);
        c += s * b; w += b;
    }
    dst.write(c / w, gid);
}

static float3 brightPart(float3 c, float threshold) { return c * smoothstep(threshold, min(threshold + 0.25, 1.01), max(c.r, max(c.g, c.b))); }

FX(motionStreaks) {
    BOUNDS
    float a = u.p[3] * M_PI_F / 180, j = hash(float2(gid)) - 0.5; float2 d = float2(cos(a), sin(a)) * u.p[2] / u.size;
    float4 c = src.sample(linClamp, uv); float3 s = 0; float w = 0;
    for (int i = -24; i <= 24; i++) {
        float t = (i + j) / 24, k = 1 - abs(t);
        s += brightPart(src.sample(linClamp, uv + d * t).rgb, u.p[1]) * k; w += k;
    }
    dst.write(addLight(c, s / w * u.p[0] * 3 * float3(u.p[4], u.p[5], u.p[6])), gid);
}

FX(starGlow) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float3 s = 0; float j = hash(float2(gid)); int n = clamp(int(u.p[3]), 2, 8);
    for (int k = 0; k < n; k++) {
        float a = (u.p[4] + 180.0 * k / n) * M_PI_F / 180; float2 d = float2(cos(a), sin(a)) * u.p[2] / u.size;
        for (int i = 0; i < 14; i++) {
            float t = (i + j) / 14, w = (1 - t) * (1 - t);
            s += (brightPart(src.sample(linClamp, uv + d * t).rgb, u.p[1]) + brightPart(src.sample(linClamp, uv - d * t).rgb, u.p[1])) * w;
        }
    }
    dst.write(addLight(c, s / 9 * u.p[0] * float3(u.p[5], u.p[6], u.p[7])), gid);
}

FX(strobe) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float on = fract(u.time * u.p[1]) < u.p[2] ? u.p[0] : 0;
    dst.write(float4(mix(c.rgb, float3(u.p[3], u.p[4], u.p[5]) * c.a, on), c.a), gid);
}

// MARK: Optical Lights

FX(lightRays) {
    BOUNDS
    float2 o = float2(u.p[3], u.p[4]), d = (o - uv) * u.p[1]; float j = hash(float2(gid)); float3 s = 0; float w = 0;
    for (int i = 0; i < 48; i++) {
        float t = (i + j) / 48, k = 1 - t;
        s += brightPart(src.sample(linClamp, uv + d * t).rgb, u.p[2]) * k; w += k;
    }
    dst.write(addLight(src.sample(linClamp, uv), s / w * u.p[0] * 1.6 * float3(u.p[5], u.p[6], u.p[7])), gid);
}

FX(anamorphicFlare) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float3 s = 0; float w = 0, j = hash(float2(gid)) - 0.5;
    for (int i = -30; i <= 30; i++) {
        float t = (i + j) / 30, k = exp(-abs(t) * 3.5);
        s += brightPart(src.sample(linClamp, uv + float2(t * u.p[2] / u.size.x, 0)).rgb, u.p[1]) * k; w += k;
    }
    dst.write(addLight(c, s / w * u.p[0] * 3 * float3(u.p[3], u.p[4], u.p[5])), gid);
}

FX(lightBurst) {
    BOUNDS ASPECT
    float2 d = (uv - float2(u.p[1], u.p[2])) * asp; float r = length(d), a = atan2(d.y, d.x) + u.time * u.p[5];
    float n = max(2.0, floor(u.p[4])), ray = pow(0.5 + 0.5 * cos(a * n), 6.0) * (0.6 + 0.4 * noise1(a * 3 + u.time, 5));
    float g = exp(-r / max(u.p[3], 0.01f) * 3) + ray * exp(-r / max(u.p[3], 0.01f) * 1.4) * 0.7;
    dst.write(addLight(src.sample(linClamp, uv), g * u.p[0] * float3(u.p[6], u.p[7], u.p[8])), gid);
}

FX(volumetricBeams) {
    BOUNDS ASPECT
    float2 d = (uv - float2(u.p[1], u.p[2])) * asp; float r = length(d), a = atan2(d.y, d.x);
    float b = fbm(float2(a * u.p[3], u.time * u.p[4]), 3) * 0.7 + fbm(float2(a * u.p[3] * 2.7 + 9, -u.time * u.p[4] * 1.3), 2) * 0.5;
    b = smoothstep(0.45, 0.95, b) * exp(-r * 1.1) * smoothstep(0.0, 0.12, r);
    dst.write(addLight(src.sample(linClamp, uv), b * u.p[0] * 1.6 * float3(u.p[5], u.p[6], u.p[7])), gid);
}

FX(opticalFlare) {
    BOUNDS ASPECT
    float2 L = float2(u.p[1], u.p[2]), d = (uv - L) * asp; float r = length(d), size = max(u.p[3], 0.05f);
    float3 tint = float3(u.p[7], u.p[8], u.p[9]), f = tint * (0.018 * size / (r * r * 9 + 0.016 * size));
    float a = atan2(d.y, d.x);
    f += tint * pow(0.5 + 0.5 * sin(a * 11 + 3 * sin(a * 4)), 8.0) * exp(-r * 6 / size) * 0.5;
    f += mix(tint, hsv(r * 2.6 / size, 0.7, 1), 0.7) * u.p[6] * 0.35 * exp(-pow((r - 0.27 * size) / 0.018, 2.0));
    f += tint * float3(0.6, 0.8, 1.3) * u.p[4] * exp(-abs(d.y) * 150) * exp(-abs(d.x) * 1.8);
    for (int i = 0; i < 7; i++) {
        float2 g = mix(L, 1 - L, 0.35 + 0.17 * i), q = (uv - g) * asp;
        float s = (0.015 + 0.02 * hash(float2(i, 3))) * (1 + size), e = length(q);
        f += u.p[5] * mix(tint, hsv(0.17 * i, 0.7, 1), 0.6) * (0.1 * smoothstep(s, s * 0.7, e) + 0.08 * exp(-pow((e - s) / 0.004, 2.0)));
    }
    f *= u.p[0] * (1 + u.p[10] * noise1(u.time * 14, 8));
    dst.write(addLight(src.sample(linClamp, uv), f), gid);
}

FX(energyBeam) {
    BOUNDS ASPECT
    float2 a = float2(u.p[1], u.p[2]) * asp, b = float2(u.p[3], u.p[4]) * asp, q = uv * asp, ab = b - a;
    float L = max(length(ab), 1e-4), t = saturate(dot(q - a, ab) / (L * L));
    float2 n = float2(-ab.y, ab.x) / L;
    float s = dot(q - a, n) + (fbm(float2(t * 9, u.time * 7), 4) - 0.5) * u.p[6] * 0.12 * sin(t * M_PI_F);
    float along = dot(q - a, ab) / L, past = max(0.0f, max(-along, along - L)), e = sqrt(s * s + past * past), w = max(u.p[5] / u.size.y, 1e-4);
    float3 tint = float3(u.p[7], u.p[8], u.p[9]);
    float3 f = float3(1) * exp(-pow(e / w, 2.0)) + tint * exp(-e / (w * 3.5)) * 0.9;
    dst.write(addLight(src.sample(linClamp, uv), f * u.p[0] * (0.9 + 0.1 * noise1(u.time * 25, 3))), gid);
}

// MARK: ContinuumFX — keying, retouching, stylising

FX(chromaKey) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = unpremul(s), k = float3(u.p[0], u.p[1], u.p[2]);
    // Compare colour without brightness, so shadows on the screen still key.
    float2 cc = float2(c.b - luma(c), c.r - luma(c)), kc = float2(k.b - luma(k), k.r - luma(k));
    float d = length(cc - kc), a = smoothstep(u.p[3], u.p[3] + max(u.p[4], 0.005f), d);
    // Remove the screen's own colour from what is left.
    float3 n = k - luma(k); float amount = max(0.0, dot(c - luma(c), n) / max(dot(n, n), 1e-4));
    c -= n * amount * u.p[5];
    dst.write(float4(max(c, 0) * s.a * a, s.a * a), gid);
}

FX(lumaKey) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float a = smoothstep(u.p[0] - u.p[1] * 0.5 - 0.001, u.p[0] + u.p[1] * 0.5 + 0.001, luma(unpremul(s)));
    dst.write(s * (u.p[2] > 0.5 ? 1 - a : a), gid);
}

FX(beauty) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = unpremul(s), sum = c; float w = 1;
    for (int i = 0; i < 32; i++) {
        float r = sqrt((i + 0.5) / 32) * u.p[1], a = i * 2.399963;
        float3 t = src.sample(linClamp, uv + float2(cos(a), sin(a)) * r / u.size).rgb;
        float k = exp(-dot(t - c, t - c) * 90); sum += t * k; w += k;
    }
    // Skin sits in a narrow band where red > green > blue.
    float skin = saturate((c.r - c.g) * 8) * saturate((c.g - c.b) * 8 + 0.4) * saturate((c.r - c.b) * 6), m = mix(1.0, skin, u.p[3]);
    float3 o = mix(c, sum / w, u.p[0] * m); o += o * (1 - o) * u.p[2] * m;
    dst.write(float4(max(o, 0) * s.a, s.a), gid);
}

FX(emboss) {
    BOUNDS
    float a = u.p[1] * M_PI_F / 180; float2 d = float2(cos(a), sin(a)) * u.p[2] / u.size; float4 c = src.sample(linClamp, uv);
    float e = luma(src.sample(linClamp, uv - d).rgb - src.sample(linClamp, uv + d).rgb);
    dst.write(float4(mix(c.rgb, float3(saturate(0.5 + e * 2)) * c.a, u.p[0]), c.a), gid);
}

FX(halftone) {
    BOUNDS
    float2 q = rot2(uv * u.size, u.p[1] * M_PI_F / 180) / max(u.p[0], 2.0f), cell = floor(q) + 0.5;
    float4 c = src.sample(linClamp, uv), m = src.sample(linClamp, rot2(cell * max(u.p[0], 2.0f), -u.p[1] * M_PI_F / 180) / u.size);
    float r = sqrt(1 - saturate(luma(unpremul(m)))) * 0.75, dot_ = smoothstep(r + 0.08, r - 0.08, length(q - cell));
    float3 paper = mix(float3(1), unpremul(m) / max(max(unpremul(m).r, max(unpremul(m).g, unpremul(m).b)), 0.05f), u.p[3]);
    dst.write(float4(mix(c.rgb, mix(paper, paper * 0.08, dot_) * c.a, u.p[2]), c.a), gid);
}

static float sobel(texture2d<float, access::sample> t, float2 uv, float2 d) {
    #define L(x, y) luma(t.sample(linClamp, uv + d * float2(x, y)).rgb)
    float a = L(-1, -1), b = L(0, -1), c = L(1, -1), e = L(-1, 0), f = L(1, 0), g = L(-1, 1), h = L(0, 1), i = L(1, 1);
    #undef L
    return length(float2(c + 2 * f + i - a - 2 * e - g, g + 2 * h + i - a - 2 * b - c));
}

FX(cartoon) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 sum = 0; float w = 0, n = max(2.0, floor(u.p[0]));
    float3 c = unpremul(s);
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        float3 t = src.sample(linClamp, uv + float2(x, y) * u.p[3] / u.size).rgb; float k = exp(-dot(t - c, t - c) * 40); sum += t * k; w += k;
    }
    float3 q = sum / w; float l = luma(q), step_ = (floor(l * n) + smoothstep(0.35, 0.65, fract(l * n))) / n;
    q *= step_ / max(l, 1e-3); q = mix(float3(luma(q)), q, 1.25);
    dst.write(float4(saturate(q) * (1 - u.p[1] * smoothstep(0.25, 0.8, sobel(src, uv, u.p[2] / u.size))) * s.a, s.a), gid);
}

// Kuwahara: each pixel takes the calmest neighbouring quadrant.
FX(oilPaint) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); int r = 4; float2 d = max(u.p[0], 0.5f) / float(r) / u.size; float best = 1e9; float3 o = s.rgb;
    for (int q = 0; q < 4; q++) {
        float2 dir = float2(q & 1 ? 1 : -1, q & 2 ? 1 : -1); float3 m = 0, m2 = 0;
        for (int y = 0; y <= r; y++) for (int x = 0; x <= r; x++) { float3 c = src.sample(linClamp, uv + float2(x, y) * dir * d).rgb; m += c; m2 += c * c; }
        m /= 25; m2 = m2 / 25 - m * m; float v = m2.r + m2.g + m2.b;
        if (v < best) { best = v; o = m; }
    }
    dst.write(float4(mix(s.rgb, o, u.p[1]), s.a), gid);
}

FX(sketch) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float e = sobel(src, uv, u.p[1] / u.size), l = luma(unpremul(c)); float2 q = float2(gid) / max(u.scale, 0.1f);
    float hatch = l < 0.35 ? step(0.5, fract((q.x + q.y) / 9)) * 0.3 : l < 0.6 ? step(0.7, fract((q.x - q.y) / 11)) * 0.2 : 0;
    float3 ink = float3(0.98, 0.97, 0.94) * (1 - saturate(smoothstep(0.08, 0.6, e) + hatch));
    dst.write(float4(mix(c.rgb, ink * c.a, u.p[0]), c.a), gid);
}

FX(hexPixelate) {
    BOUNDS
    float s = max(u.p[0], 2.0f); float2 q = uv * u.size / s, r = float2(1, 1.7320508), h = r * 0.5;
    float2 a = q - r * floor(q / r) - h, b = q - h - r * floor((q - h) / r) - h, g = dot(a, a) < dot(b, b) ? a : b;
    dst.write(src.sample(linClamp, (q - g) * s / u.size), gid);
}

FX(outline) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float a = 0;
    for (int i = 0; i < 24; i++) { float t = i * 2 * M_PI_F / 24; float2 d = float2(cos(t), sin(t)) * u.p[0] / u.size;
        a = max(a, max(src.sample(linZero, uv + d).a, src.sample(linZero, uv + d * 0.5).a)); }
    a *= u.p[4] * (1 - c.a);
    dst.write(float4(c.rgb + float3(u.p[1], u.p[2], u.p[3]) * a, c.a + a), gid);
}

// aux: blurred copy
FX2(dropShadow) {
    BOUNDS
    float a = u.p[2] * M_PI_F / 180; float4 c = src.sample(linClamp, uv);
    float s = aux.sample(linZero, uv - float2(cos(a), sin(a)) * u.p[1] / u.size).a * u.p[0] * (1 - c.a);
    dst.write(float4(c.rgb + float3(u.p[4], u.p[5], u.p[6]) * s, c.a + s), gid);
}

FX2(clarity) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float l = luma(unpremul(c)), b = luma(unpremul(aux.sample(linClamp, uv)));
    float k = clamp((l - b) * u.p[0], -0.3f, 0.3f) * (1 - pow(abs(2 * l - 1), 3.0));
    dst.write(float4(max(c.rgb * (1 + k / max(l, 0.08f)), 0), c.a), gid);
}

// MARK: Transition effects: progress 0 shows the layer, 1 hides it

FX(linearWipe) {
    BOUNDS
    float a = u.p[1] * M_PI_F / 180; float2 d = float2(cos(a), sin(a)); float r = (abs(d.x) + abs(d.y)) * 0.5, s = max(u.p[2], 0.002f);
    float x = (dot(uv - 0.5, d) / r + 1) * 0.5;
    dst.write(src.sample(linClamp, uv) * smoothstep(0.0, 1.0, (x - u.p[0] * (1 + s) + s) / s), gid);
}

FX(radialWipe) {
    BOUNDS ASPECT
    float2 d = (uv - 0.5) * asp; float x = fract(atan2(d.x, -d.y) / (2 * M_PI_F) - u.p[1] / 360 + 1), s = max(u.p[2], 0.002f);
    dst.write(src.sample(linClamp, uv) * smoothstep(0.0, 1.0, (x - u.p[0] * (1 + s) + s) / s), gid);
}

FX(irisWipe) {
    BOUNDS ASPECT
    float2 d = (uv - float2(u.p[2], u.p[3])) * asp; float s = max(u.p[1], 0.002f), x = 1 - length(d) / (length(asp) * 0.5 + length(float2(u.p[2], u.p[3]) - 0.5) * 1.2);
    dst.write(src.sample(linClamp, uv) * smoothstep(0.0, 1.0, (x - u.p[0] * (1 + s) + s) / s), gid);
}

FX(blindsWipe) {
    BOUNDS
    float x = fract(dot(uv - 0.5, float2(cos(u.p[2] * M_PI_F / 180), sin(u.p[2] * M_PI_F / 180))) * max(u.p[1], 1.0f) + 0.5), s = max(u.p[3], 0.01f);
    dst.write(src.sample(linClamp, uv) * smoothstep(0.0, 1.0, (x - u.p[0] * (1 + s) + s) / s), gid);
}

FX(gridWipe) {
    BOUNDS
    float2 q = floor(uv * float2(max(u.p[1], 1.0f), max(floor(u.p[1] * u.size.y / u.size.x), 1.0)));
    float h = mix(hash(q + 3), q.y / max(u.p[1], 1.0f), u.p[2]), s = 0.25;
    dst.write(src.sample(linClamp, uv) * smoothstep(0.0, 1.0, (h - u.p[0] * (1 + s) + s) / s), gid);
}

FX(noiseDissolve) {
    BOUNDS
    float n = fbm(uv * u.size / max(u.p[1], 1.0f), 4), s = max(u.p[2], 0.01f); n = saturate((n - 0.2) / 0.6);
    dst.write(src.sample(linClamp, uv) * smoothstep(0.0, 1.0, (n - u.p[0] * (1 + s) + s) / s), gid);
}

FX(burnDissolve) {
    BOUNDS
    float n = saturate((fbm(uv * u.size / max(u.p[1], 1.0f), 5) - 0.2) / 0.6), x = n - u.p[0] * 1.15 + 0.15;
    float4 c = src.sample(linClamp, uv) * step(0.0, x); float e = u.p[0] > 0.001 ? smoothstep(0.14, 0.0, x) * step(0.0, x) : 0;
    c.rgb = mix(c.rgb, hsv(u.p[2] + 0.08 * (1 - e), 0.85, 1) * (0.4 + 1.6 * e) * c.a, e);
    dst.write(c, gid);
}

FX(lumaDissolve) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float l = luma(unpremul(c)), s = max(u.p[1], 0.01f); if (u.p[2] > 0.5) l = 1 - l;
    dst.write(c * smoothstep(0.0, 1.0, (l - u.p[0] * (1 + s) + s) / s), gid);
}

FX(displaceDissolve) {
    BOUNDS
    float2 q = uv * u.size / max(u.p[2], 2.0f), o = float2(fbm(q, 3), fbm(q + 23.7, 3)) - 0.5;
    dst.write(src.sample(linMirror, uv + o * 2 * u.p[1] * u.p[0] / u.size) * (1 - smoothstep(0.35, 1.0, u.p[0])), gid);
}

// MARK: Deep Bloom

kernel void bloomPrefilter(texture2d<float, access::sample> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]],
                           constant FXU &u [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    // Linear light, and values above 1 stay above 1.
    float3 l = pow(max(src.sample(linClamp, uv).rgb, 0), 2.2) * exp2(u.p[0]);
    float b = max(l.r, max(l.g, l.b)), t = pow(u.p[2], 2.2), knee = max(t * 0.6, 0.02), s = clamp(b - t + knee, 0.0f, 2 * knee);
    s = max(s * s / (4 * knee), b - t);
    dst.write(float4(min(l * max(s, 0.0f) / max(b, 1e-4), 60.0f), 1), gid);
}

struct BloomU { float weight; float carry; float2 pad; };
kernel void bloomUp(texture2d<float, access::sample> wide [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]],
                    texture2d<float, access::sample> fine [[texture(2)]], constant BloomU &u [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    float2 d = 1 / float2(wide.get_width(), wide.get_height());
    float3 w = 4 * wide.sample(linClamp, uv).rgb;
    w += 2 * (wide.sample(linClamp, uv + float2(d.x, 0)).rgb + wide.sample(linClamp, uv - float2(d.x, 0)).rgb + wide.sample(linClamp, uv + float2(0, d.y)).rgb + wide.sample(linClamp, uv - float2(0, d.y)).rgb);
    w += wide.sample(linClamp, uv + d).rgb + wide.sample(linClamp, uv - d).rgb + wide.sample(linClamp, uv + float2(d.x, -d.y)).rgb + wide.sample(linClamp, uv + float2(-d.x, d.y)).rgb;
    dst.write(float4(w / 16 * u.carry + fine.sample(linClamp, uv).rgb * u.weight, 1), gid);
}

// aux: finished bloom in linear light. p: exposure intensity threshold radius falloff tint quality
FX2(deepBloom) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float3 g = aux.sample(linClamp, uv).rgb * u.p[1] * float3(u.p[5], u.p[6], u.p[7]);
    float3 l = pow(max(c.rgb, 0), 2.2) + g;
    // Roll off instead of clipping, so bright cores keep their colour.
    l = mix(l, 1 - exp(-l * 1.35), smoothstep(0.55, 1.4, max(l.r, max(l.g, l.b))) * 0.6 * saturate(u.p[1] * 3));
    float3 o = pow(l, 1 / 2.2);
    dst.write(float4(o, saturate(max(c.a, max(o.r, max(o.g, o.b))))), gid);
}

// MARK: Motion Blur Pro: aux holds motion in its own pixels per source frame

FX2(vectorBlur) {
    BOUNDS
    float2 px = 1 / float2(aux.get_width(), aux.get_height()), v = aux.sample(linClamp, uv).xy * px * u.p[0] / 360; int n = clamp(int(u.p[1]), 4, 48);
    float phase = u.p[2] / 360 / max(u.p[0] / 360, 0.01f), m = u.p[3] / u.size.y, len = length(v);
    if (len > m) v *= m / len;
    float4 c = 0; float w = 0, j = hash(float2(gid)) - 0.5;
    for (int i = 0; i < n; i++) {
        float t = (i + 0.5 + j) / n - 0.5 + phase; float2 q = uv + v * t;
        // Pixels that are standing still don't smear into moving ones.
        float2 o = aux.sample(linClamp, q).xy * px * u.p[0] / 360; float k = 0.15 + saturate(length(o) / max(len, 1e-5));
        c += src.sample(linClamp, q) * k; w += k;
    }
    dst.write(len < 0.5 / u.size.x ? src.sample(linClamp, uv) : c / w, gid);
}

FX2(motionVectors) {
    BOUNDS
    float2 v = aux.sample(linClamp, uv).xy; float4 c = src.sample(linClamp, uv);
    float3 k = hsv(atan2(v.y, v.x) / (2 * M_PI_F) + 0.5, 1, saturate(length(v) * u.p[1] * 0.15));
    dst.write(float4(mix(c.rgb, k * c.a, u.p[0]), c.a), gid);
}

// MARK: Cinematic Looks

static float curve5(float x, thread const float *y) {
    x = saturate(x) * 4; int i = min(int(x), 3); float t = x - i;
    float a = y[max(i - 1, 0)], b = y[i], c = y[i + 1], d = y[min(i + 2, 4)];
    // Monotone-limited Catmull–Rom: no overshoot between points.
    float m0 = (c - a) * (i > 0 ? 0.5 : 1), m1 = (d - b) * (i < 3 ? 0.5 : 1), s = c - b;
    m0 = s * m0 <= 0 ? 0 : clamp(m0, -3 * abs(s), 3 * abs(s)); m1 = s * m1 <= 0 ? 0 : clamp(m1, -3 * abs(s), 3 * abs(s));
    float t2 = t * t, t3 = t2 * t;
    return (2 * t3 - 3 * t2 + 1) * b + (t3 - 2 * t2 + t) * m0 + (3 * t2 - 2 * t3) * c + (t3 - t2) * m1;
}

FX(curves) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = unpremul(s);
    float m[5] = { u.p[0], u.p[1], u.p[2], u.p[3], u.p[4] };
    for (int k = 0; k < 3; k++) {
        float q[5] = { 0, 0.25f + u.p[5 + k * 3], 0.5f + u.p[6 + k * 3], 0.75f + u.p[7 + k * 3], 1 };
        c[k] = curve5(curve5(c[k], q), m) + max(c[k] - 1, 0.0f);
    }
    dst.write(float4(max(c, 0) * s.a, s.a), gid);
}

FX(hslSelective) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 h = toHSL(saturate(unpremul(s)));
    float d = abs(fract(h.x - u.p[0] + 0.5) - 0.5), k = (1 - smoothstep(u.p[1], u.p[1] + max(u.p[2], 0.005f), d)) * smoothstep(0.03, 0.15, h.y);
    h = float3(fract(h.x + u.p[3] / 360 * k + 1), saturate(h.y * (1 + u.p[4] * k)), saturate(h.z + u.p[5] * k * h.z * (1 - h.z) * 2));
    dst.write(float4(fromHSL(h) * s.a, s.a), gid);
}

FX(skinTone) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = saturate(unpremul(s)), h = toHSL(c);
    float d = fract(h.x - 0.055 + 0.5) - 0.5, k = (1 - smoothstep(0.035, 0.07, abs(d))) * smoothstep(0.08, 0.2, h.y) * smoothstep(0.06, 0.2, h.z);
    float3 o = h;
    o.x = fract(h.x - d * k * u.p[3] + u.p[0] * 0.03 * k + 1); o.y = saturate(h.y * (1 + u.p[1] * k)); o.z = saturate(h.z + u.p[2] * 0.25 * k * (1 - h.z));
    dst.write(float4(fromHSL(o) * s.a, s.a), gid);
}

kernel void fx_lut(texture2d<float, access::sample> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]],
                   texture3d<float, access::sample> table [[texture(2)]], constant FXU &u [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = saturate(unpremul(s)); float n = table.get_width();
    float3 o = table.sample(linClamp, (c * (n - 1) + 0.5) / n).rgb;
    dst.write(float4(max(mix(c, o, u.p[0]), 0) * s.a, s.a), gid);
}

FX(channelMixer) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = unpremul(s);
    float3 o = float3(dot(c, float3(u.p[0], u.p[1], u.p[2])), dot(c, float3(u.p[3], u.p[4], u.p[5])), dot(c, float3(u.p[6], u.p[7], u.p[8])));
    dst.write(float4(max(o, 0) * s.a, s.a), gid);
}

FX(blackAndWhite) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = unpremul(s), w = float3(u.p[1], u.p[2], u.p[3]); float l = dot(c, w) / max(w.r + w.g + w.b, 0.05f);
    dst.write(float4(mix(c, float3(l), u.p[0]) * s.a, s.a), gid);
}

FX(duotone) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = unpremul(s); float l = smoothstep(0.0, 1.0, saturate(luma(c)));
    dst.write(float4(mix(c, mix(float3(u.p[1], u.p[2], u.p[3]), float3(u.p[4], u.p[5], u.p[6]), l), u.p[0]) * s.a, s.a), gid);
}

FX(gradientMap) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = unpremul(s); float l = saturate(luma(c));
    float3 a = float3(u.p[1], u.p[2], u.p[3]), b = float3(u.p[4], u.p[5], u.p[6]), d = float3(u.p[7], u.p[8], u.p[9]);
    dst.write(float4(mix(c, l < 0.5 ? mix(a, b, l * 2) : mix(b, d, l * 2 - 1), u.p[0]) * s.a, s.a), gid);
}

FX(tealOrange) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = unpremul(s); float l = saturate(luma(c));
    float warm = saturate((c.r - c.b) * 3 + 0.5); float3 t = mix(float3(-0.10, 0.03, 0.09), float3(0.11, 0.02, -0.10), warm * smoothstep(0.05, 0.6, l + u.p[1] * 0.3));
    dst.write(float4(max(c + t * u.p[0] * (0.35 + 1.3 * l * (1 - l) * 2), 0) * s.a, s.a), gid);
}

FX(bleachBypass) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = unpremul(s), l = float3(luma(c));
    float3 o = select(1 - 2 * (1 - l) * (1 - c), 2 * l * c, l < 0.5);
    dst.write(float4(max(mix(c, mix(o, l, 0.25), u.p[0]), 0) * s.a, s.a), gid);
}

// MARK: Film Lab

FX2(halation) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float3 b = brightPart(aux.sample(linClamp, uv).rgb, u.p[2]); float l = luma(unpremul(c));
    dst.write(addLight(c, luma(b) * u.p[0] * 2 * hsv(u.p[3], 0.85, 1) * (1 - 0.6 * l)), gid);
}

struct Stock { float3 shadow; float3 high; float contrast, saturation, fade, warmth; };
constant Stock stocks[8] = {
    { float3(0.00, 0.01, 0.03), float3(1.03, 1.00, 0.94), 0.22, 1.08, 0.02, 0.05 },   // Daylight print
    { float3(0.02, 0.00, 0.02), float3(1.06, 0.99, 0.88), 0.10, 0.92, 0.05, 0.12 },   // Golden portrait
    { float3(-0.01, 0.02, 0.05), float3(0.95, 1.01, 1.03), 0.25, 0.95, 0.01, -0.10 }, // Tungsten night
    { float3(0.01, 0.03, 0.02), float3(1.02, 1.03, 0.92), 0.15, 0.85, 0.07, 0.02 },   // Green negative
    { float3(0.05, 0.02, 0.06), float3(1.02, 0.97, 0.90), -0.05, 0.75, 0.12, 0.08 },  // Faded seventies
    { float3(0.00, 0.00, 0.00), float3(1.05, 1.00, 0.98), 0.42, 1.25, 0.00, 0.03 },   // Punchy slide
    { float3(0.03, 0.03, 0.05), float3(0.98, 1.00, 1.02), 0.05, 0.60, 0.09, -0.04 },  // Pale documentary
    { float3(0.01, 0.01, 0.01), float3(1.00, 0.99, 0.96), 0.30, 0.00, 0.04, 0.00 },   // Silver black and white
};
FX(filmStock) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 c = unpremul(s); Stock k = stocks[clamp(int(u.p[0]), 0, 7)];
    // Film's shoulder and toe, then the colour response of the stock.
    float3 o = c * float3(1 + k.warmth, 1, 1 - k.warmth); o = mix(o, smoothstep(0.0, 1.0, saturate(o)), k.contrast);
    float l = luma(o); o = mix(float3(l), o, k.saturation - 0.25 * smoothstep(0.7, 1.0, l));
    o = o * k.high + k.shadow * (1 - o) * 2; o = o * (1 - (k.fade + u.p[2]) * 0.9) + (k.fade + u.p[2]) * 0.55;
    dst.write(float4(max(mix(c, o, u.p[1]), 0) * s.a, s.a), gid);
}

static float scratchMask(float2 uv, float2 size, float t, float count) {
    float v = 0;
    for (int i = 0; i < int(count); i++) {
        float h = hash(float2(i, floor(t * 7) + i * 3)); if (h < 0.55) continue;
        float x = hash(float2(i * 1.7, floor(t * 2.3) + 5)) + 0.004 * noise1(uv.y * 4 + t, i);
        v += exp(-pow((uv.x - x) * size.x / (0.6 + 0.9 * hash(float2(i, 9))), 2.0)) * step(0.25, vnoise(float2(i * 9, uv.y * 6 + t * 3))) * (hash(float2(i, 2)) > 0.4 ? 1.0 : -0.8);
    }
    return v;
}
static float dustMask(float2 uv, float2 size, float t, float amount, float grain) {
    float v = 0, f = floor(t * 18); float2 asp = float2(size.x / size.y, 1);
    for (int i = 0; i < 14; i++) {
        float2 o = float2(hash(float2(i, f)), hash(float2(f, i * 2.3 + 1))); if (hash(float2(i * 5.1, f + 7)) > amount) continue;
        float2 d = rot2((uv - o) * asp, hash(float2(i, f + 3)) * 6.28); float r = (0.002 + 0.006 * hash(float2(f + 11, i))) * grain;
        d.x *= 0.25 + 0.75 * hash(float2(i, 4)); d += (vnoise(uv * 160 + i) - 0.5) * r;
        v += smoothstep(r, r * 0.5, length(d)) * (i % 3 == 0 ? -1.0 : 1.0);
    }
    return v;
}
static float2 weave(float t, float2 amount) { return float2(noise1(t * 7, 41) + 0.4 * noise1(t * 17, 42), noise1(t * 9, 43) + 0.5 * noise1(t * 21, 44)) * amount; }

FX(filmScratches) { BOUNDS float4 c = src.sample(linClamp, uv); float v = scratchMask(uv, u.size, u.time * u.p[2], u.p[1]) * u.p[0]; dst.write(float4(clamp(c.rgb + v * c.a, 0, c.a), c.a), gid); }
FX(filmDust) { BOUNDS float4 c = src.sample(linClamp, uv); float v = dustMask(uv, u.size, u.time, u.p[0], u.p[1]); dst.write(float4(clamp(c.rgb + v * 0.85 * c.a, 0, c.a), c.a), gid); }
FX(gateWeave) { BOUNDS dst.write(src.sample(linMirror, uv + weave(u.time * u.p[1], u.p[0] / u.size)), gid); }

FX(filmDamage) {
    BOUNDS
    float t = u.time; float2 q = uv + weave(t, u.p[3] / u.size); float jump = hash(float2(floor(t * 5), 77)) > 1 - u.p[4] * 0.25 ? (hash(float2(floor(t * 24), 78)) - 0.5) * 0.12 : 0;
    float4 c = src.sample(linMirror, q + float2(0, jump));
    float v = scratchMask(uv, u.size, t, 7) * u.p[0] + dustMask(uv, u.size, t, u.p[1], 1.3) * 0.9, f = 1 + u.p[2] * 0.5 * noise1(t * 17, 3);
    dst.write(float4(clamp(c.rgb * f + v * c.a, 0, c.a), c.a), gid);
}

FX(filmBurn) {
    BOUNDS ASPECT
    float t = u.time * u.p[1]; float2 q = uv * asp; float n = fbm(q * 1.4 + float2(t, -t * 0.6), 4), edge = max(abs(uv.x - 0.5), abs(uv.y - 0.5)) * 2;
    float b = smoothstep(0.5, 1.0, n * 0.9 + edge * 0.55 - 0.25 + 0.15 * noise1(t * 3, 6)) * u.p[0];
    dst.write(addLight(src.sample(linClamp, uv), float3(1, 1, 1) * pow(b, 3.0) + hsv(u.p[2] + 0.06 * n, 0.95, 1) * b), gid);
}

// MARK: Analog Signal

static float3 toYIQ(float3 c) { return float3(dot(c, float3(0.299, 0.587, 0.114)), dot(c, float3(0.596, -0.274, -0.322)), dot(c, float3(0.211, -0.523, 0.312))); }
static float3 fromYIQ(float3 c) { return float3(c.x + 0.956 * c.y + 0.621 * c.z, c.x - 0.272 * c.y - 0.647 * c.z, c.x - 1.106 * c.y + 1.703 * c.z); }

FX(vhs) {
    BOUNDS
    float t = u.time, line = floor(uv.y * 480), j = (hash(float2(line, floor(t * 30))) - 0.5) * 0.004 * u.p[2] + noise1(uv.y * 7 + t * 2, 5) * 0.003 * u.p[2];
    float bar = smoothstep(0.03, 0.0, abs(fract(uv.y + t * 0.11) - 0.5) - 0.01) * u.p[0]; j += bar * (hash(float2(line, floor(t * 30) + 3)) - 0.5) * 0.09;
    float2 q = uv + float2(j, 0); float4 c = src.sample(linMirror, q);
    // Brightness is soft; colour is far softer and arrives late.
    float y = 0; float2 iq = 0; float w = 0;
    for (int i = -4; i <= 4; i++) {
        y += toYIQ(src.sample(linMirror, q + float2(i * 0.0007, 0)).rgb).x;
        float k = 5 - abs(i); iq += toYIQ(src.sample(linMirror, q + float2((i * 0.004 + 0.006) * u.p[1], 0)).rgb).yz * k; w += k;
    }
    float3 o = fromYIQ(float3(y / 9, iq / w * 1.15));
    o += (hash(float2(gid) + fract(t) * 91) - 0.5) * u.p[3] * 0.5 + bar * hash(float2(uv.x * 40 + t, line)) * 0.35;
    if (uv.y > 0.985) { float h = hash(float2(line, floor(t * 30))); o = mix(o, src.sample(linMirror, uv + float2(0.12 * h, 0)).rgb * 0.7 + h * 0.2, u.p[0]); }
    dst.write(float4(clamp(mix(c.rgb, o * float3(1.03, 1, 0.97), u.p[4]), 0, max(c.a, 0.0f)), c.a), gid);
}

FX(crt) {
    BOUNDS
    float2 d = uv * 2 - 1; d *= 1 + u.p[0] * 0.18 * float2(d.y * d.y, d.x * d.x); float2 q = d * 0.5 + 0.5;
    float in_ = step(abs(d.x), 1.0f) * step(abs(d.y), 1.0f); float4 c = src.sample(linClamp, q);
    float pitch = max(u.p[4], 1.5f), l = 0.5 + 0.5 * cos(q.y * u.size.y / pitch * 2 * M_PI_F); float3 o = c.rgb;
    o *= 1 - u.p[1] * 0.6 * (1 - l) * (1 - 0.4 * luma(o));
    int k = int(fmod(float(gid.x) / max(pitch / 3, 1.0f), 3.0)); float3 m = float3(k == 0, k == 1, k == 2);
    o *= mix(float3(1), 0.55 + 1.35 * m, u.p[2]); o *= 1 + 0.35 * u.p[1];
    o += u.p[3] * 0.25 * (src.sample(linClamp, q + float2(3, 0) / u.size).rgb + src.sample(linClamp, q - float2(3, 0) / u.size).rgb);
    o *= 1 - 0.35 * u.p[0] * dot(d, d) * 0.5;
    dst.write(float4(min(o * in_, max(c.a, 1 - in_)), max(c.a * in_, 1 - in_)), gid);
}

FX(scanLines) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float l = 0.5 + 0.5 * sin((uv.y * u.size.y / max(u.p[1], 2.0f) + u.time * u.p[2]) * 2 * M_PI_F);
    dst.write(float4(c.rgb * (1 - u.p[0] * l), c.a), gid);
}

FX(analogNoise) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float2 q = floor(uv * u.size / float2(max(u.p[1] * 2, 1.0f), max(u.p[1], 1.0f))); float t = floor(u.time * 30);
    float3 n = float3(hash(q + t * 1.31), hash(q * 1.3 + t * 2.17), hash(q * 1.7 + t * 0.73)) - 0.5;
    n = mix(float3(n.r), n, u.p[2]); float s = 1 + step(0.985, hash(float2(q.y, t))) * 3;
    dst.write(float4(clamp(c.rgb + n * u.p[0] * s * c.a, 0, c.a), c.a), gid);
}

FX(analogInterference) {
    BOUNDS
    float t = u.time * u.p[1], w = sin(uv.y * u.p[2] * 6.28 + t * 9) * sin(uv.y * 3 - t * 2) * u.p[0];
    float4 c = src.sample(linMirror, uv + float2(w * 0.02, 0)); float h = sin((uv.x * 0.6 + uv.y * u.p[2] * 2 + t) * 40) * 0.5 + 0.5;
    dst.write(float4(clamp(c.rgb * (1 - 0.25 * u.p[0] * h) + float3(0.1, 0.02, 0.12) * u.p[0] * h * c.a, 0, c.a), c.a), gid);
}

FX(trackingDistortion) {
    BOUNDS
    float y = fract(uv.y + u.time * u.p[1] * 0.3), h = max(u.p[2], 0.01f), k = smoothstep(h, 0.0, abs(y - 0.5)); float line = floor(uv.y * u.size.y / 3), t = floor(u.time * 30);
    float x = k * u.p[0] * (0.25 * (hash(float2(line, t)) - 0.5) + 0.18 * sin(y * 30));
    float4 c = src.sample(linMirror, uv + float2(x, 0)); float n = step(0.8, hash(float2(floor(uv.x * 90) + t, line))) * k * u.p[0];
    dst.write(float4(min(c.rgb + n * 0.6 * c.a, c.a), c.a), gid);
}

FX(tapeDamage) {
    BOUNDS
    float t = floor(u.time * max(u.p[1], 0.5f)), v = 0, x = 0;
    for (int i = 0; i < 4; i++) {
        if (hash(float2(i, t)) > u.p[0]) continue;
        float y = hash(float2(t, i + 3)), h = 0.004 + 0.02 * hash(float2(i + 9, t)), k = smoothstep(h, h * 0.3, abs(uv.y - y));
        x += k * (hash(float2(t, i + 5)) - 0.5) * 0.3; v += k * step(0.45, hash(float2(floor(uv.x * 60 + i * 7), floor(uv.y * u.size.y / 2) + t)));
    }
    float4 c = src.sample(linMirror, uv + float2(x, 0));
    dst.write(float4(mix(c.rgb, float3(0.85) * c.a, saturate(v) * 0.8), c.a), gid);
}

FX(signalLoss) {
    BOUNDS
    float t = floor(u.time * max(u.p[1], 0.5f)), lost = step(1 - u.p[0], hash(float2(t, 12))), roll = lost * hash(float2(t, 3)); float2 q = float2(uv.x + lost * (hash(float2(floor(uv.y * 90), t)) - 0.5) * 0.12, fract(uv.y + roll));
    float4 c = src.sample(linMirror, q); float n = hash(float2(gid) * 0.7 + fract(u.time) * 57);
    float bar = smoothstep(0.02, 0.0, abs(q.y - 0.01));
    dst.write(float4(mix(c.rgb, float3(n) * c.a, lost * (0.45 + 0.4 * hash(float2(floor(uv.y * 14), t)))) * (1 - bar * lost), c.a), gid);
}

FX(oldTV) {
    BOUNDS
    float t = u.time; float2 q = float2(uv.x + 0.002 * sin(uv.y * 40 + t * 8), fract(uv.y + (u.p[0] > 0 ? smoothstep(0.85, 1.0, fract(t * 0.23)) * u.p[0] : 0)));
    float4 c = src.sample(linMirror, q); float3 g = src.sample(linMirror, q - float2(0.02, 0)).rgb; float3 o = mix(c.rgb, g, u.p[1] * 0.45);
    o = mix(o, float3(luma(o)) * float3(0.95, 1, 0.98), u.p[3]); o += (hash(float2(gid) + fract(t) * 37) - 0.5) * u.p[2] * 0.6 * c.a;
    float2 d = uv * 2 - 1; o *= (0.92 + 0.08 * sin(t * 37)) * (1 - 0.45 * dot(d, d) * 0.5) * (0.88 + 0.12 * sin(uv.y * u.size.y * 1.05));
    dst.write(float4(clamp(o * 1.15, 0, c.a), c.a), gid);
}

FX(rgbDisplacement) {
    BOUNDS
    float t = floor(u.time * max(u.p[2], 0.5f)), y = floor(uv.y * u.size.y / max(u.p[1], 1.0f)); float2 k = u.p[0] / u.size.x;
    float r = (hash(float2(y, t)) - 0.5) * k.x, b = (hash(float2(y + 50, t + 4)) - 0.5) * k.x;
    float4 g = src.sample(linClamp, uv), cr = src.sample(linClamp, uv + float2(r * 2, 0)), cb = src.sample(linClamp, uv + float2(b * 2, 0));
    dst.write(float4(cr.r, g.g, cb.b, max(g.a, max(cr.a, cb.a))), gid);
}

static float glyph(uint bits, float2 q) {
    if (q.x < 0 || q.y < 0 || q.x >= 3 || q.y >= 5) return 0;
    return float((bits >> (14 - (uint(q.y) * 3 + uint(q.x)))) & 1);
}
constant uint digits[11] = { 0x7B6F, 0x2C97, 0x73E7, 0x73CF, 0x5BC9, 0x79CF, 0x79EF, 0x7249, 0x7BEF, 0x7BCF, 0x0410 };
FX(camcorder) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float k = u.size.x / 1080 * max(u.p[1], 0.2f); float2 q = uv * u.size; float v = 0; float3 ink = float3(0.95);
    float2 e = min(q, u.size - q) / k; float m = 60;
    // Frame corners.
    if (min(e.x, e.y) > m && min(e.x, e.y) < m + 6 && max(e.x, e.y) < m + 110) v = 1;
    float cell = 9 * k; float2 r = (q - float2(150, 110) * k) / cell;
    if (fract(u.time) < 0.6 && length(q - float2(118, 132) * k) < 17 * k) { v = 1; ink = float3(1, 0.12, 0.1); }
    v = max(v, max(glyph(0x6BAD, r), max(glyph(0x79A7, r - float2(4, 0)), glyph(0x7927, r - float2(8, 0)))));
    // Running timecode, bottom left.
    float2 z = (q - float2(100 * k, u.size.y - 155 * k)) / cell; int s = int(u.time), f = int(fract(u.time) * 30);
    int code[11] = { (s / 36000) % 10, (s / 3600) % 10, 10, (s / 600) % 6, (s / 60) % 10, 10, (s / 10) % 6, s % 10, 10, f / 10, f % 10 };
    int i = int(floor(z.x / 4)); if (i >= 0 && i < 11) v = max(v, glyph(digits[code[i]], z - float2(i * 4, 0)));
    // Battery, top right.
    float2 b = (q - float2(u.size.x - 215 * k, 112 * k)) / k;
    if (b.x > 0 && b.y > 0 && b.x < 96 && b.y < 40) { bool rim = b.x < 5 || b.y < 5 || b.x > 91 || b.y > 35; bool bar = b.x > 11 && b.x < 64 && b.y > 11 && b.y < 29 && fmod(b.x - 11, 19) < 14; if (rim || bar) v = 1; }
    if (b.x >= 96 && b.x < 103 && b.y > 12 && b.y < 28) v = 1;
    float a = v * u.p[0];
    dst.write(float4(mix(c.rgb, ink * max(c.a, a), a), max(c.a, a)), gid);
}

// MARK: GlitchFX and TwitchFX

static float beatStep(float time, float rate, float seed, float chance) {
    float t = floor(time * max(rate, 0.1f)), f = fract(time * max(rate, 0.1f));
    return hash(float2(t, seed + 31)) < chance ? exp(-f * 3) * (hash(float2(t, seed)) * 2 - 1) : 0;
}
FX(twitchZoom) { BOUNDS float k = abs(beatStep(u.time, u.p[1], u.p[2], u.p[3])) * u.p[0]; dst.write(src.sample(linMirror, (uv - 0.5) / (1 + k) + 0.5), gid); }
FX(twitchSlide) { BOUNDS float2 k = float2(beatStep(u.time, u.p[1], u.p[2], u.p[3]), beatStep(u.time, u.p[1], u.p[2] + 9, u.p[3]) * 0.6) * u.p[0] / u.size; dst.write(src.sample(linMirror, uv + k), gid); }
FX(twitchRotate) { BOUNDS ASPECT float a = beatStep(u.time, u.p[1], u.p[2], u.p[3]) * u.p[0] * M_PI_F / 180; dst.write(src.sample(linMirror, rot2((uv - 0.5) * asp, a) / asp / (1 + abs(a) * 0.6) + 0.5), gid); }
FX(twitchBlur) {
    BOUNDS
    float k = abs(beatStep(u.time, u.p[1], u.p[2], u.p[3])) * u.p[0] / u.size.x; float4 c = 0;
    for (int i = -12; i <= 12; i++) c += src.sample(linMirror, uv + float2(k * i / 12, 0));
    dst.write(c / 25, gid);
}

FX(digitalTear) {
    BOUNDS
    float t = floor(u.time * max(u.p[2], 0.5f)), n = max(floor(u.p[1]), 1.0), x = 0;
    for (int i = 0; i < int(min(n, 24.0f)); i++) { float y = hash(float2(i, t)), h = 0.01 + 0.09 * hash(float2(t, i + 7)); if (abs(uv.y - y) < h * 0.5) x = (hash(float2(i + 13, t)) - 0.5) * u.p[0]; }
    dst.write(src.sample(linMirror, uv + float2(x, 0)), gid);
}

FX(pixelDisplacement) {
    BOUNDS
    float t = floor(u.time * max(u.p[2], 0.5f)); float2 b = max(u.p[1], 2.0f) / u.size, q = floor(uv / b); float h = hash(q + t * 3.7);
    float2 o = h > 1 - u.p[0] * 0.7 ? (float2(hash(q + t), hash(q.yx + t * 1.9)) - 0.5) * 0.35 * u.p[0] : float2(0);
    float4 c = src.sample(linMirror, uv + o); if (h > 1 - u.p[0] * 0.12) c.rgb = c.a - c.rgb;
    dst.write(c, gid);
}

FX(channelShift) {
    BOUNDS
    float4 r = src.sample(linClamp, uv - float2(u.p[0], u.p[1]) / u.size), g = src.sample(linClamp, uv - float2(u.p[2], u.p[3]) / u.size), b = src.sample(linClamp, uv - float2(u.p[4], u.p[5]) / u.size);
    dst.write(float4(r.r, g.g, b.b, max(g.a, max(r.a, b.a))), gid);
}

FX(exposurePulse) {
    BOUNDS
    float4 c = src.sample(linClamp, uv); float f = exp(-fract(u.time * max(u.p[1], 0.05f) + u.p[3]) * u.p[2]);
    dst.write(float4(min(pow(pow(max(c.rgb, 0), 2.2) * exp2(u.p[0] * f), 1 / 2.2), max(c.a, 0.0f)), c.a), gid);
}

FX(pixelStretch) {
    BOUNDS
    float a = u.p[2] * M_PI_F / 180; float2 d = float2(cos(a), sin(a)) / u.size; float4 c = src.sample(linClamp, uv); float t = u.p[1]; int n = 40; float len = u.p[0] / n;
    // Drags bright pixels along a line, like sorting without the sort.
    for (int i = 1; i <= n; i++) { float4 s = src.sample(linClamp, uv - d * len * i); if (luma(s.rgb) < t) break; if (luma(s.rgb) > luma(c.rgb)) c = mix(c, s, 0.6); }
    dst.write(c, gid);
}

FX(glitchBars) {
    BOUNDS
    float t = floor(u.time * max(u.p[2], 0.5f)); float4 c = src.sample(linClamp, uv);
    for (int i = 0; i < 6; i++) {
        if (hash(float2(i, t + 21)) > u.p[0]) continue;
        float2 o = float2(hash(float2(i, t)), hash(float2(t, i + 2))), s = float2(0.08 + 0.4 * hash(float2(i + 4, t)), 0.004 + 0.03 * hash(float2(t, i + 6))) * u.p[1];
        if (abs(uv.x - o.x) < s.x && abs(uv.y - o.y) < s.y) c.rgb = mix(c.rgb, hsv(hash(float2(i + 8, t)), 0.8, 1) * c.a, 0.75);
    }
    dst.write(c, gid);
}

// MARK: Enhance — conventional image processing, no neural network

FX(denoise) {
    BOUNDS
    float4 s = src.sample(linClamp, uv); float3 sum = 0; float w = 0, k2 = 0.0008 + u.p[0] * u.p[0] * 0.02; int r = 3; float2 d = max(u.p[1], 0.5f) / float(r) / u.size;
    // Compare a small patch average, so noise itself doesn't decide what is similar.
    #define P(q) ((src.sample(linClamp, (q) + d * 0.5).rgb + src.sample(linClamp, (q) - d * 0.5).rgb) * 0.5)
    float3 c = P(uv);
    for (int y = -r; y <= r; y++) for (int x = -r; x <= r; x++) {
        float2 q = uv + float2(x, y) * d; float3 t = P(q) - c; float k = exp(-dot(t, t) / k2 - (x * x + y * y) / 12.0); sum += src.sample(linClamp, q).rgb * k; w += k;
    }
    #undef P
    float3 o = sum / w; o += (s.rgb - o) * u.p[2] * 0.5;
    dst.write(float4(mix(s.rgb, o, saturate(u.p[0] * 3)), s.a), gid);
}

// aux: this frame, before and after: raw pictures of the clip.
kernel void fx_temporalDenoise(texture2d<float, access::sample> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]],
                               texture2d<float, access::sample> now [[texture(2)]], texture2d<float, access::sample> before [[texture(3)]], texture2d<float, access::sample> after [[texture(4)]],
                               constant FXU &u [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    BOUNDS
    float2 d = 1.5 / float2(now.get_width(), now.get_height()); float3 c = now.sample(linClamp, uv).rgb, sum = c; float w = 1, k2 = 0.0006 + 0.012 * (1 - u.p[1]);
    float ea = 0, eb = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 q = uv + float2(x, y) * d; float3 a = now.sample(linClamp, q).rgb, p = before.sample(linClamp, q).rgb - a, n = after.sample(linClamp, q).rgb - a; ea += dot(p, p); eb += dot(n, n);
    }
    float wa = exp(-ea / 9 / k2), wb = exp(-eb / 9 / k2);
    sum += before.sample(linClamp, uv).rgb * wa + after.sample(linClamp, uv).rgb * wb; w += wa + wb;
    float4 s = src.sample(linClamp, uv);
    dst.write(float4(max(s.rgb + (sum / w - c) * u.p[0], 0), s.a), gid);
}

FX(deblock) {
    BOUNDS
    // Smooths across 8×8 block borders where the step is small enough to be an artefact.
    float b = max(u.p[1], 2.0f); float2 m = float2(fmod(float(gid.x), b), fmod(float(gid.y), b)); float4 c = src.read(gid); float3 o = c.rgb; float lim = 0.02 + 0.10 * u.p[0]; float2 px = 1 / u.size;
    for (int k = 0; k < 2; k++) {
        float p = k == 0 ? m.x : m.y, dist = min(p, b - 1 - p); if (dist > 1.5) continue;
        float2 d = k == 0 ? float2(px.x, 0) : float2(0, px.y); float3 s = (src.sample(linClamp, uv - d * 2).rgb + src.sample(linClamp, uv - d).rgb + c.rgb + src.sample(linClamp, uv + d).rgb + src.sample(linClamp, uv + d * 2).rgb) / 5;
        float3 e = abs(s - c.rgb); if (max(e.r, max(e.g, e.b)) < lim) o = mix(o, s, 0.85 * u.p[0]);
    }
    // Mosquito noise around edges.
    float3 a = 0; float w = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) { float3 t = src.sample(linClamp, uv + float2(x, y) * px).rgb; float g = exp(-dot(t - o, t - o) / (0.004 * u.p[0] + 1e-4)); a += t * g; w += g; }
    dst.write(float4(mix(o, a / w, u.p[0] * 0.7), c.a), gid);
}

// Runs at twice the source size: samples stretch along edges, then stay inside the local range.
FX(edgeUpscale) {
    BOUNDS
    float2 n = float2(src.get_width(), src.get_height()), p = uv * n - 0.5, f = fract(p), base = floor(p) + 0.5;
    #define S(x, y) src.sample(linClamp, (base + float2(x, y)) / n)
    float4 a = S(0, 0), b = S(1, 0), c = S(0, 1), d = S(1, 1);
    float gx = luma((b + d - a - c).rgb), gy = luma((c + d - a - b).rgb), g = length(float2(gx, gy)); float2 dir = g > 1e-4 ? float2(gx, gy) / g : float2(1, 0); float k = saturate(g * 6);
    float4 sum = 0; float w = 0;
    for (int y = -1; y <= 2; y++) for (int x = -1; x <= 2; x++) {
        float2 o = float2(x, y) - f, r = float2(dot(o, dir), dot(o, float2(-dir.y, dir.x))); r *= float2(1 + 0.25 * k, 1 - 0.45 * k);
        float q = min(dot(r, r), 4.0f), v = (1 - 0.25 * q); v = v * v * (1 - (0.55 + 0.25 * u.p[0]) * q) ; sum += S(x, y) * v; w += v;
    }
    #undef S
    float4 lo = min(min(a, b), min(c, d)), hi = max(max(a, b), max(c, d)), o = sum / max(w, 1e-3);
    dst.write(clamp(o, lo, hi), gid);
}
