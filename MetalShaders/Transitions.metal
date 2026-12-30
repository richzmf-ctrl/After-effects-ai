#include "ShaderCommon.h"

// Every kernel in this file takes `progress`: 0 shows the whole layer, 1 hides it.
// Positions are measured from the middle in units of the frame's height.

static inline float ease(float t) { t = saturate(t); return t * t * (3 - 2 * t); }
// One element's own 0…1 when elements start one after another. `order` is 0 for the first, 1 for the last.
static inline float staggered(float p, float order, float spread) { return saturate(p * (1 + spread) - order * spread); }
static inline bool inside(float2 uv) { return uv.x >= 0 && uv.y >= 0 && uv.x <= 1 && uv.y <= 1; }

FX(frameCrop) {
    // The crop to the frame itself happens before the first effect; this adds the bars.
    BOUNDS
    float2 e = min(uv, 1 - uv) - float2(u.p[1], u.p[2]); float2 s = max(1 / u.size, u.p[3] * 0.2);
    float a = u.p[1] > 0 ? saturate(e.x / s.x + 0.5) : 1, b = u.p[2] > 0 ? saturate(e.y / s.y + 0.5) : 1;
    float4 c = src.sample(linClamp, uv) * a * b; c.a = mix(c.a, 1, (1 - a * b) * u.p[4]);
    dst.write(c, gid);
}

FX(slantedPanel) {
    BOUNDS ASPECT
    float a = u.p[1] * M_PI_F / 180; float2 n = float2(cos(a), sin(a)), h = asp * 0.5;
    float reach = abs(n.x) * h.x + abs(n.y) * h.y, half_ = u.p[0] * reach * 1.002, x = abs(dot((uv - 0.5) * asp, n) - u.p[2] * reach);
    float px = 1 / u.size.y, cover = saturate((half_ - x) / px + 0.5);
    float4 c = src.sample(linClamp, uv) * cover;
    // A bright rule along both cut edges, gone once the panel fills the frame.
    float w = u.p[3] * px, line = w > 0 ? smoothstep(w, w * 0.4, abs(x - half_ + w)) * cover * u.p[4] * saturate((1 - u.p[0]) * 12) : 0;
    dst.write(float4(mix(c.rgb, float3(c.a), saturate(line)), c.a), gid);
}

static inline float inkField(float2 q, float t) {
    float2 w = float2(fbm(q * 0.7 + float2(t, 3.1), 2), fbm(q * 0.7 + float2(8.3, -t), 2)) - 0.5;
    return saturate((fbm(q + w * 2.4, 3) - 0.22) / 0.56);
}

FX(liquidWipe) {
    // Drops of ink that grow, merge and carry the picture with them.
    BOUNDS
    float2 q = uv * u.size / max(u.p[1], 1.0f); float t = u.time * 0.5, s = max(u.p[2], 0.004f) * 0.5;
    float n = inkField(q, t), x = n - u.p[0] * (1 + 2 * s) + s;
    float2 g = float2(inkField(q + float2(0.05, 0), t) - n, inkField(q + float2(0, 0.05), t) - n) / 0.05;
    float a = smoothstep(0.0, s, x), rim = u.p[0] > 0.001 ? smoothstep(0.16, 0.0, x) * a : 0;
    float4 c = src.sample(linMirror, uv - g * rim * 0.035);
    // Lit from the top left, like the edge of a thick liquid.
    float light = dot(g / max(length(g), 1e-3), float2(-0.6, -0.8)) * rim * u.p[3];
    c.rgb = light > 0 ? mix(c.rgb, float3(c.a), saturate(light)) : c.rgb * (1 + max(light, -0.8f));
    dst.write(c * a, gid);
}

static inline float shapeDistance(int kind, float2 p) {
    if (kind == 1) {
        // Heart, measured from its middle.
        p = float2(abs(p.x), 0.58 - p.y);
        if (p.y + p.x > 1) return length(p - float2(0.25, 0.75)) - 0.35355;
        float2 a = p - float2(0, 1), b = p - 0.5 * max(p.x + p.y, 0.0f);
        return sqrt(min(dot(a, a), dot(b, b))) * (p.x > p.y ? 1 : -1);
    }
    if (kind == 2) { p = abs(p); return max(p.x * 0.8660254 + p.y * 0.5, p.y) - 1; }
    if (kind == 3) { p = abs(p); return (p.x + p.y - 1) * 0.70711; }
    // Five-pointed star.
    float2 k1 = float2(0.809017, -0.587785), k2 = float2(-k1.x, k1.y);
    p = float2(abs(p.x), -p.y); p -= 2 * max(dot(k1, p), 0.0f) * k1; p -= 2 * max(dot(k2, p), 0.0f) * k2; p = float2(abs(p.x), p.y - 1);
    float2 ba = 0.45 * float2(-k1.y, k1.x) - float2(0, 1); float h = clamp(dot(p, ba) / dot(ba, ba), 0.0f, 1.0f);
    float2 e = p - ba * h; return length(e) * (p.y * ba.x - p.x * ba.y > 0 ? 1 : -1);
}

FX(shapeWipe) {
    BOUNDS ASPECT
    int kind = clamp(int(u.p[1] + 0.5), 0, 3); float2 q = rot2((uv - 0.5) * asp, -u.p[2] * M_PI_F / 180 * u.p[0]);
    // How much larger than the frame each outline must be to cover it.
    float need = kind == 0 ? 2.7 : kind == 1 ? 2.6 : kind == 2 ? 1.17 : 1.45;
    float r = pow(1 - u.p[0], 1.5) * length(asp) * 0.5 * need, d = r > 1e-4 ? shapeDistance(kind, q / r) * r : 1;
    float s = max(u.p[3] * 0.25, 1.5 / u.size.y);
    dst.write(src.sample(linClamp, uv) * (u.p[0] <= 0.0005 ? 1.0 : smoothstep(s * 0.5, -s * 0.5, d)), gid);
}

FX(lightWipe) {
    // A bar of light that takes the picture away behind it.
    BOUNDS
    float a = u.p[1] * M_PI_F / 180; float2 d = float2(cos(a), sin(a)); float r = (abs(d.x) + abs(d.y)) * 0.5, w = max(u.p[2], 0.005f);
    float x = (dot(uv - 0.5, d) / r + 1) * 0.5 - mix(-w * 3, 1 + w * 3, u.p[0]);
    float4 c = src.sample(linClamp, uv) * smoothstep(-0.004, 0.004, x);
    float core = exp(-x * x / (w * w * 0.05)), halo = exp(-abs(x) / w), g = saturate((core + halo * 0.6) * u.p[3]);
    float3 l = mix(hsv(u.p[4], 0.65, 1), float3(1), saturate(core));
    dst.write(float4(l * g + c.rgb * (1 - g), g + c.a * (1 - g)), gid);
}

FX(panelSlide) {
    // Strips that leave in alternating directions.
    BOUNDS ASPECT
    float a = u.p[2] * M_PI_F / 180, n = max(1.0, floor(u.p[1] + 0.5)); float2 dir = float2(cos(a), sin(a)), side = float2(-dir.y, dir.x), q = (uv - 0.5) * asp;
    float across = (abs(side.x) * asp.x + abs(side.y)) * 0.5, along = abs(dir.x) * asp.x + abs(dir.y);
    float i = clamp(floor((dot(q, side) / across + 1) * 0.5 * n), 0.0f, n - 1), t = staggered(u.p[0], n > 1 ? i / (n - 1) : 0, u.p[3]);
    float2 at = (q - dir * (fmod(i, 2) < 0.5 ? 1 : -1) * t * t * along * 1.01) / asp + 0.5;
    dst.write(inside(at) ? src.sample(linClamp, at) : float4(0), gid);
}

FX(paperRip) {
    // The picture tears along a line and both halves drift apart.
    BOUNDS ASPECT
    float a = u.p[1] * M_PI_F / 180; float2 along = float2(cos(a), sin(a)), n = float2(-along.y, along.x), q = (uv - 0.5) * asp;
    float reach = abs(n.x) * asp.x * 0.5 + abs(n.y) * 0.5, len = abs(along.x) * asp.x * 0.5 + abs(along.y) * 0.5, p = u.p[0];
    float open = ease((p - 0.18) / 0.82) * reach * 1.4, turn = ease((p - 0.18) / 0.82) * 0.22, run = mix(-len, len * 1.6, saturate(p / 0.3));
    float4 o = 0;
    for (int k = 0; k < 2; k++) {
        float s = k == 0 ? -1 : 1; float2 m = rot2(q - n * s * open, s * turn); float2 at = m / asp + 0.5;
        if (!inside(at)) continue;
        float v = dot(m, along), jag = (fbm(float2(v * 9, 1.7), 4) - 0.5) * u.p[2] * 0.5 + (vnoise(float2(v * 90, 4)) - 0.5) * u.p[2] * 0.05;
        float d = (dot(m, n) - jag) * s;
        if (d < 0) continue;
        float4 c = src.sample(linClamp, at);
        // Bare paper shows along the tear, only as far as it has run.
        float w = u.p[3] / u.size.y * (0.35 + 1.3 * vnoise(float2(v * 30, s * 7 + 20))), white = smoothstep(w, w * 0.7, d) * smoothstep(0.0, 0.08, run - v);
        c.rgb = mix(c.rgb, float3(0.95, 0.94, 0.91) * c.a * (0.86 + 0.14 * vnoise(at * u.size / 3)), white);
        o = c;
    }
    dst.write(o, gid);
}

FX(pageCurl) {
    // The page rolls up around a cylinder that crosses the frame.
    BOUNDS ASPECT
    float a = u.p[1] * M_PI_F / 180; float2 dir = float2(cos(a), sin(a)), q = (uv - 0.5) * asp;
    float reach = (abs(dir.x) * asp.x + abs(dir.y)) * 0.5, r = max(u.p[2], 0.02f) * reach, axis = mix(reach, -reach - r * 1.05, u.p[0]);
    float x = dot(q, dir), d = x - axis; float2 base = q - dir * x; float4 o = 0;
    if (d < r) {
        float under = d > 0 ? axis + asin(saturate(d / r)) * r : x;
        float over = d > 0 ? axis + (M_PI_F - asin(saturate(d / r))) * r : axis + M_PI_F * r - d;
        float2 front = (base + dir * under) / asp + 0.5, back = (base + dir * over) / asp + 0.5;
        if (inside(front)) {
            o = src.sample(linClamp, front);
            float shade = d > 0 ? 1 - 0.55 * d / r : 1;
            // Soft shadow just beside the part that has already turned over.
            if (d <= 0 && over > reach) shade = 1 - 0.45 * exp((reach - over) * 9 / reach);
            o.rgb *= shade;
        }
        if (inside(back)) {
            float4 c = src.sample(linClamp, back); float bend = d > 0 ? sqrt(saturate(1 - d * d / (r * r))) : 1;
            o = float4(mix(c.rgb, float3(0.93, 0.92, 0.9) * c.a, 0.72) * (0.45 + 0.55 * bend), c.a);
        }
    }
    dst.write(o, gid);
}

FX(doorSwing) {
    // Two halves hinged at the outer edges swing open, away from the viewer.
    BOUNDS ASPECT
    float2 h = asp * 0.5, q = (uv - 0.5) * asp; bool tall = u.p[1] > 0.5;
    if (tall) { q = q.yx; h = h.yx; }
    float D = max(u.p[2], 0.6f) * h.x * 2, t = u.p[0] * (M_PI_F * 0.5 + atan2(h.x, D)), c = cos(t), s = sin(t), side = q.x < 0 ? -1 : 1, x = -abs(q.x);
    float along = D * (x + h.x) / max(D * c - x * s, 1e-4f); float4 o = 0;
    if (D * c - x * s > 1e-4 && along >= 0 && along <= h.x) {
        float y = q.y * (D + along * s) / D; float2 at = float2((along - h.x) * -side, y);
        if (abs(y) <= h.y) { if (tall) at = at.yx; o = src.sample(linClamp, at / asp + 0.5); o.rgb *= 1 - 0.65 * saturate(s) * (0.5 + 0.5 * along / h.x); }
    }
    dst.write(o, gid);
}

FX(tileTurn) {
    // A grid of tiles, each turning round its own upright axis. The leaving picture
    // uses the first half of the turn, the arriving one the second.
    BOUNDS ASPECT
    float2 count = max(floor(float2(u.p[1], u.p[2]) + 0.5), 1.0), cell = floor(uv * count), mid = (cell + 0.5) / count, h = asp / count * 0.5, q = (uv - mid) * asp;
    float a = u.p[3] * M_PI_F / 180; float2 d = float2(cos(a), sin(a)); float order = saturate(dot(mid - 0.5, d) / (abs(d.x) + abs(d.y)) + 0.5);
    bool arrives = u.p[4] > 0.5; float t = ease(staggered(arrives ? 1 - u.p[0] : u.p[0], order, 1.1)), turn = (arrives ? t - 1 : t) * M_PI_F;
    float4 o = 0;
    if (arrives ? t >= 0.5 : t < 0.5) {
        float D = max(h.x, h.y) * 5, c = cos(turn), s = sin(turn), k = D * c - q.x * s, x = q.x * D / max(k, 1e-4f), y = q.y * (D + x * s) / D;
        if (k > 1e-4 && abs(x) <= h.x && abs(y) <= h.y) { o = src.sample(linClamp, float2(x, y) / asp + mid); o.rgb *= 0.3 + 0.7 * c * c; }
    }
    dst.write(o, gid);
}

FX(shatter) {
    // Glass that breaks from a point: pieces fly towards the viewer, turn and fall.
    BOUNDS ASPECT
    float p = u.p[0]; int n = clamp(int(u.p[1] + 0.5), 2, 9), m = max(1, int(float(n) / asp.x + 0.5));
    if (p <= 0.0005) { dst.write(src.sample(linClamp, uv), gid); return; }
    float2 q = uv * asp, cells = float2(float(n), float(m)), size = asp / cells, hit = float2(u.p[4], u.p[5]) * asp;
    float4 o = 0; float nearest = 0;
    for (int j = 0; j < m; j++) for (int i = 0; i < n; i++) {
        float2 id = float2(float(i), float(j)), jitter = float2(hash(id + 1.7), hash(id + 9.2)), seed = (id + 0.15 + 0.7 * jitter) * size;
        float2 away = seed - hit; float far = length(away) / length(asp), t = staggered(p, far, 0.7) * 1.02, z = 1 + t * t * u.p[2] * (0.5 + jitter.x);
        if (z < nearest || t >= 1) continue;
        float2 fly = away * t * u.p[2] * 1.1 + float2((jitter.y - 0.5) * 0.3 * t, 0.9 * t * t) * u.p[2];
        float2 l = rot2(q - seed - fly, -(jitter.x - 0.5) * 2 * t * u.p[3] * M_PI_F / 180) / z;
        if (max(abs(l.x) / size.x, abs(l.y) / size.y) > 1.5) continue;
        // Is this the piece the point belonged to before it broke?
        float2 at = l + seed, home = floor(at / size); float own = length(l), other = 9;
        for (int b = -1; b <= 1; b++) for (int a = -1; a <= 1; a++) {
            float2 k = home + float2(float(a), float(b));
            if ((k.x == id.x && k.y == id.y) || k.x < 0 || k.y < 0 || k.x >= cells.x || k.y >= cells.y) continue;
            other = min(other, length(at - (k + 0.15 + 0.7 * float2(hash(k + 1.7), hash(k + 9.2))) * size));
        }
        if (own > other || !inside(at / asp)) continue;
        float4 c = src.sample(linClamp, at / asp);
        float edge = smoothstep(0.012, 0.0, (other - own) * z) * smoothstep(0.0, 0.06, p), glint = pow(saturate(sin((jitter.x + t * 1.4) * 9)), 12.0) * t * 0.7;
        c.rgb = mix(c.rgb * (1 - 0.35 * t), float3(c.a), saturate(edge * 0.75 + glint));
        o = c * (1 - smoothstep(0.75, 1.0, t)); nearest = z;
    }
    dst.write(o, gid);
}

FX(tunnel) {
    // The picture opens from the middle into a tunnel lined with itself.
    BOUNDS ASPECT
    float2 d = (uv - 0.5) * asp; float r = max(length(d), 1e-3), m = u.p[0], a = atan2(d.y, d.x) / M_PI_F + u.p[2] * 0.12 / (r + 0.12);
    float4 wall = src.sample(linMirror, float2(a, 0.22 / r + u.time * u.p[1])), plain = src.sample(linMirror, 0.5 + d * (1 - 0.35 * m) / asp);
    wall.rgb *= smoothstep(0.0, 0.32, r) * (1 + 0.3 * m);
    float reach = m * (length(asp) * 0.5 + 0.35), k = m >= 0.999 ? 1 : smoothstep(reach, reach - 0.3, r) * step(0.001, m);
    float4 o = mix(plain, wall, k);
    dst.write(float4(min(o.rgb, o.a), o.a), gid);
}
