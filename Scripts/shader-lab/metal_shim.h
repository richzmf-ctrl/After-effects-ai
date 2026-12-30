// Just enough of the Metal Shading Language for clang++ to type-check the app's
// shaders on Linux and to run compute kernels on the CPU. Overloads are spelled
// out instead of templated, so calls that Metal finds ambiguous fail here too.
#pragma once
#pragma clang diagnostic ignored "-Wunknown-attributes"
#pragma clang diagnostic ignored "-Wgcc-compat"
typedef unsigned int uint;
#define V(T, n) typedef T T##n __attribute__((ext_vector_type(n)));
V(float, 2) V(float, 3) V(float, 4) V(int, 2) V(int, 3) V(int, 4) V(uint, 2) V(uint, 3)
#undef V
#define M_PI_F 3.14159265358979323846f
#define constant const
#define thread
#define device
#define kernel static
#define vertex static
#define fragment static
#define F static inline __attribute__((overloadable, unused))

F float2 mk2(float x) { return (float2){x, x}; } F float2 mk2(float x, float y) { return (float2){x, y}; } F float2 mk2(uint2 v) { return (float2){(float)v.x, (float)v.y}; } F float2 mk2(float2 v) { return v; }
F float3 mk3(float x) { return (float3){x, x, x}; } F float3 mk3(float x, float y, float z) { return (float3){x, y, z}; } F float3 mk3(float2 v, float z) { return (float3){v.x, v.y, z}; } F float3 mk3(float x, float2 v) { return (float3){x, v.x, v.y}; }
F float4 mk4(float x) { return (float4){x, x, x, x}; } F float4 mk4(float x, float y, float z, float w) { return (float4){x, y, z, w}; }
F float4 mk4(float3 v, float w) { return (float4){v.x, v.y, v.z, w}; } F float4 mk4(float2 a, float2 b) { return (float4){a.x, a.y, b.x, b.y}; } F float4 mk4(float2 a, float z, float w) { return (float4){a.x, a.y, z, w}; }

#define EACH(n) for (int i = 0; i < n; i++)
#define U1(name, expr) F float name(float x) { return expr; } \
    F float2 name(float2 v) { float2 r; EACH(2) r[i] = name((float)v[i]); return r; } F float3 name(float3 v) { float3 r; EACH(3) r[i] = name((float)v[i]); return r; } F float4 name(float4 v) { float4 r; EACH(4) r[i] = name((float)v[i]); return r; }
#define U2(name, expr) F float name(float x, float y) { return expr; } \
    F float2 name(float2 a, float2 b) { float2 r; EACH(2) r[i] = name((float)a[i], (float)b[i]); return r; } F float3 name(float3 a, float3 b) { float3 r; EACH(3) r[i] = name((float)a[i], (float)b[i]); return r; } F float4 name(float4 a, float4 b) { float4 r; EACH(4) r[i] = name((float)a[i], (float)b[i]); return r; }
#define U3(name, expr) F float name(float x, float y, float z) { return expr; } \
    F float2 name(float2 a, float2 b, float2 c) { float2 r; EACH(2) r[i] = name((float)a[i], (float)b[i], (float)c[i]); return r; } F float3 name(float3 a, float3 b, float3 c) { float3 r; EACH(3) r[i] = name((float)a[i], (float)b[i], (float)c[i]); return r; } F float4 name(float4 a, float4 b, float4 c) { float4 r; EACH(4) r[i] = name((float)a[i], (float)b[i], (float)c[i]); return r; }
U1(asin, __builtin_asinf(x)) U1(sin, __builtin_sinf(x)) U1(cos, __builtin_cosf(x)) U1(tan, __builtin_tanf(x)) U1(exp, __builtin_expf(x)) U1(exp2, __builtin_exp2f(x)) U1(log, __builtin_logf(x)) U1(sqrt, __builtin_sqrtf(x)) U1(floor, __builtin_floorf(x)) U1(ceil, __builtin_ceilf(x))
U1(abs, __builtin_fabsf(x)) U1(fract, x - __builtin_floorf(x)) U1(saturate, x != x ? 0 : __builtin_fminf(__builtin_fmaxf(x, 0), 1))
U2(min, __builtin_fminf(x, y)) U2(max, __builtin_fmaxf(x, y)) U2(pow, __builtin_powf(x, y)) U2(fmod, __builtin_fmodf(x, y)) U2(atan2, __builtin_atan2f(x, y)) U2(step, y < x ? 0.0f : 1.0f)
U3(clamp, __builtin_fminf(__builtin_fmaxf(x, y), z)) U3(mix, x + (y - x) * z)
F float smoothstep(float a, float b, float x) { float t = saturate((x - a) / (b - a)); return t * t * (3 - 2 * t); }
F float3 smoothstep(float a, float b, float3 x) { float3 r; EACH(3) r[i] = smoothstep(a, b, (float)x[i]); return r; }
F float2 mix(float2 a, float2 b, float t) { return a + (b - a) * t; } F float3 mix(float3 a, float3 b, float t) { return a + (b - a) * t; } F float4 mix(float4 a, float4 b, float t) { return a + (b - a) * t; }
F int min(int a, int b) { return a < b ? a : b; } F int max(int a, int b) { return a > b ? a : b; } F int abs(int a) { return a < 0 ? -a : a; } F int clamp(int x, int a, int b) { return min(max(x, a), b); }
F float dot(float2 a, float2 b) { return a.x * b.x + a.y * b.y; } F float dot(float3 a, float3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; } F float dot(float4 a, float4 b) { return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w; }
F float length(float2 a) { return sqrt(dot(a, a)); } F float length(float3 a) { return sqrt(dot(a, a)); }
F float3 cross(float3 a, float3 b) { return a.yzx * b.zxy - a.zxy * b.yzx; }
F float3 select(float3 a, float3 b, int3 c) { return (float3){c.x ? b.x : a.x, c.y ? b.y : a.y, c.z ? b.z : a.z}; } F float select(float a, float b, bool c) { return c ? b : a; }
F bool any(int2 v) { return v.x || v.y; }

namespace metal {
enum class access { sample, read, write };
enum class filter { nearest, linear };
enum class address { clamp_to_edge, clamp_to_zero, mirrored_repeat, repeat };
struct sampler { filter f; address a; constexpr sampler(filter f, address a) : f(f), a(a) {} };

template <typename T, access A = access::sample> struct texture2d {
    float4 *px; int w, h;
    uint get_width() const { return w; }
    uint get_height() const { return h; }
    float4 at(int x, int y, address a) const {
        if (a == address::clamp_to_zero && (x < 0 || y < 0 || x >= w || y >= h)) return 0;
        if (a == address::mirrored_repeat) { int m = 2 * w, n = 2 * h; x = ((x % m) + m) % m; y = ((y % n) + n) % n; if (x >= w) x = m - 1 - x; if (y >= h) y = n - 1 - y; }
        return px[clamp(y, 0, h - 1) * w + clamp(x, 0, w - 1)];
    }
    float4 sample(sampler s, float2 uv) const {
        static_assert(A == access::sample, "texture is not sampleable");
        if (!(uv.x > -1e4f && uv.x < 1e4f && uv.y > -1e4f && uv.y < 1e4f)) return at(0, 0, s.a);
        if (s.f == filter::nearest) return at((int)floor((float)uv.x * w), (int)floor((float)uv.y * h), s.a);
        float2 p = uv * (float2){(float)w, (float)h} - 0.5f, f = fract(p); int x = (int)floor((float)p.x), y = (int)floor((float)p.y);
        return mix(mix(at(x, y, s.a), at(x + 1, y, s.a), f.x), mix(at(x, y + 1, s.a), at(x + 1, y + 1, s.a), f.x), f.y);
    }
    float4 read(uint2 p) const { static_assert(A != access::write, "texture is write-only"); return at(p.x, p.y, address::clamp_to_edge); }
    void write(float4 c, uint2 p) const { static_assert(A == access::write, "texture is not writable"); px[p.y * w + p.x] = c; }
};
template <typename T, access A = access::sample> struct texture3d {
    float4 *px; int n;
    uint get_width() const { return n; }
    float4 at(int x, int y, int z) const { return px[(clamp(z, 0, n - 1) * n + clamp(y, 0, n - 1)) * n + clamp(x, 0, n - 1)]; }
    float4 sample(sampler, float3 q) const {
        float3 p = q * (float)n - 0.5f, f = fract(p); int x = (int)floor((float)p.x), y = (int)floor((float)p.y), z = (int)floor((float)p.z); float4 r[2];
        EACH(2) r[i] = mix(mix(at(x, y, z + i), at(x + 1, y, z + i), f.x), mix(at(x, y + 1, z + i), at(x + 1, y + 1, z + i), f.x), f.y);
        return mix(r[0], r[1], f.z);
    }
};
}
