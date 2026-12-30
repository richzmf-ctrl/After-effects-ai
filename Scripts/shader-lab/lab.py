#!/usr/bin/env python3
"""Type-checks the Metal shaders with clang and runs every effect on the CPU.

usage: lab.py OUT_DIR CATALOG_JSON [--clang PATH] [effect ...]

Needs clang++, numpy and Pillow. This is a development aid: the app's own tests
run the same kernels on Metal. Prints one line per effect and fails when an
effect does nothing, returns NaN, or a shader does not type-check.
"""
import json, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw

here = Path(__file__).resolve().parent
shaders = here.parent.parent / "MetalShaders"
args = sys.argv[1:]
clang = "clang++"
if "--clang" in args:
    i = args.index("--clang"); clang = args[i + 1]; del args[i:i + 2]
out, catalog, only = Path(args[0]), json.loads(Path(args[1]).read_text()), args[2:]
out.mkdir(parents=True, exist_ok=True)


def translate(text):
    text = re.sub(r'#include [<"][^>"]+[>"]', "", text)
    text = re.sub(r"\[\[[^\]]*\]\]", "", text)
    return re.sub(r"\bfloat([234])\(", r"mk\1(", text)


source = "#include \"%s\"\nnamespace metal {}\n" % (here / "metal_shim.h")
source += translate((shaders / "ShaderCommon.h").read_text().replace("#pragma once", ""))
names = {}
for f in ["Shaders.metal", "Effects.metal", "Transitions.metal"]:
    text = (shaders / f).read_text()
    source += "\n#line 1 \"%s\"\n" % f + translate(text)
    for macro, n in re.findall(r"^\s*(FX2?)\((\w+)\)", text, re.M):
        names[n] = 2 if macro == "FX2" else 1
missing = [d["id"] for d in catalog if d["id"] not in names and d["id"] not in ("lut", "temporalDenoise")]
if missing:
    sys.exit("no kernel for: " + ", ".join(missing))

source += """
extern "C" { int printf(const char *, ...); struct FILE; FILE *fopen(const char *, const char *); unsigned long fread(void *, unsigned long, unsigned long, FILE *); unsigned long fwrite(const void *, unsigned long, unsigned long, FILE *); int fclose(FILE *); void *malloc(unsigned long); int strcmp(const char *, const char *); double atof(const char *); int atoi(const char *); void *aligned_alloc(unsigned long, unsigned long); }
typedef texture2d<float, access::sample> In; typedef texture2d<float, access::write> Out;
static In make(int w, int h) { return In{(float4 *)aligned_alloc(16, 16ul * w * h), w, h}; }
template <typename K> static In run(int w, int h, K k) { In o = make(w, h); Out d{o.px, w, h}; for (uint y = 0; y < (uint)h; y++) for (uint x = 0; x < (uint)w; x++) k(d, (uint2){x, y}); return o; }
static In load(const char *p, int w, int h) { In t = make(w, h); FILE *f = fopen(p, "rb"); fread(t.px, 16, (unsigned long)w * h, f); fclose(f); return t; }
static In gauss(In s, float sigma) {
    while (sigma > 6 && s.w > 16) { In p = s; s = run(p.w / 2, p.h / 2, [&](Out d, uint2 g) { resample(p, d, g); }); sigma /= 2; }
    In a = s; BlurU h{(float2){1.0f / a.w, 0}, sigma, 0}, v{(float2){0, 1.0f / a.h}, sigma, 0};
    In b = run(a.w, a.h, [&](Out d, uint2 g) { blur1D(a, d, h, g); }); return run(a.w, a.h, [&](Out d, uint2 g) { blur1D(b, d, v, g); });
}
int main(int n, char **a) {
    const char *id = a[1]; int w = atoi(a[2]), h = atoi(a[3]); In src = load(a[4], w, h), before = load(a[5], w, h); FXU u; u.time = atof(a[7]); u.scale = atof(a[8]); u.size = (float2){(float)w, (float)h};
    for (int i = 0; i < 16; i++) u.p[i] = 9 + i < n ? atof(a[9 + i]) : 0;
    In aux = src, o = src; bool done = false; int ow = w, oh = h;
    if (!strcmp(id, "gaussianBlur")) { In b = gauss(src, u.p[0] / 2); o = run(w, h, [&](Out d, uint2 g) { fx_gaussianBlur(b, d, u, g); }); done = true; }
    if (!strcmp(id, "glow")) { In t = run(w / 2, h / 2, [&](Out d, uint2 g) { glowThreshold(src, d, u.p[1], g); }); float r = u.p[2] / 2; In g0 = gauss(t, max(0.4f, r * 0.06f)), g1 = gauss(t, max(0.4f, r * 0.2f)), g2 = gauss(t, max(0.4f, r * 0.5f));
        o = run(w, h, [&](Out d, uint2 g) { glowCombine(src, d, g0, g1, g2, u, g); }); done = true; }
    if (!strcmp(id, "deepBloom")) { In l[9]; int c = clamp((int)u.p[8], 3, 8); l[0] = run(w / 2, h / 2, [&](Out d, uint2 g) { bloomPrefilter(src, d, u, g); });
        for (int i = 1; i < c; i++) { In p = l[i - 1]; l[i] = gauss(run(max(1, p.w / 2), max(1, p.h / 2), [&](Out d, uint2 g) { resample(p, d, g); }), 1.2f); }
        In acc = l[c - 1]; float total = 0; for (int i = 0; i < c; i++) total += pow(1 - 0.75f * u.p[4], (float)i);
        for (int i = c - 2; i >= 0; i--) { BloomU b{pow(1 - 0.75f * u.p[4], (float)i) / total, i == c - 2 ? pow(1 - 0.75f * u.p[4], (float)(c - 1)) / total : 1, 0}; In f = l[i], q = acc; acc = run(f.w, f.h, [&](Out d, uint2 g) { bloomUp(q, d, f, b, g); }); }
        aux = acc; }
    if (!strcmp(id, "lensBlur")) src = gauss(src, max(0.4f, u.p[0] * 0.07f));
    if (!strcmp(id, "dropShadow")) aux = gauss(src, max(0.4f, u.p[3] / 2)); if (!strcmp(id, "clarity")) aux = gauss(src, u.p[1] / 2); if (!strcmp(id, "halation")) aux = gauss(src, u.p[1] / 2);
    if (!strcmp(id, "vectorBlur") || !strcmp(id, "motionVectors")) {
        In pa[6], pb[6]; for (int i = 0; i < 5; i++) { In x = i ? pa[i - 1] : before, y = i ? pb[i - 1] : src; pa[i] = run(x.w / 2, x.h / 2, [&](Out d, uint2 g) { lumaLevel(x, d, g); }); pb[i] = run(x.w / 2, x.h / 2, [&](Out d, uint2 g) { lumaLevel(y, d, g); }); }
        In f = pa[4]; for (int i = 4; i >= 0; i--) { FlowU fu{i == 4 ? 0.0f : 1.0f, 2, 0}; In c = f, r = run(pa[i].w, pa[i].h, [&](Out d, uint2 g) { lkFlow(pa[i], d, pb[i], c, fu, g); }); f = run(r.w, r.h, [&](Out d, uint2 g) { flowSmooth(r, d, pa[i], g); }); }
        aux = f; float4 m = f.at(f.w / 2, f.h / 2, address::clamp_to_edge); printf("flow %.2f %.2f ", (float)m.x * 2, (float)m.y * 2); }
    if (!strcmp(id, "edgeUpscale")) { ow *= 2; oh *= 2; }
    if (!strcmp(id, "temporalDenoise")) { o = run(w, h, [&](Out d, uint2 g) { fx_temporalDenoise(src, d, src, before, before, u, g); }); done = true; }
    if (!strcmp(id, "lut")) { int k = 17; texture3d<float, access::sample> t{(float4 *)aligned_alloc(16, 16ul * k * k * k), k}; for (int z = 0; z < k; z++) for (int y = 0; y < k; y++) for (int x = 0; x < k; x++) t.px[(z * k + y) * k + x] = (float4){z / 16.0f, y / 16.0f, x / 16.0f, 1};
        o = run(w, h, [&](Out d, uint2 g) { fx_lut(src, d, t, u, g); }); done = true; }
"""
for n, k in names.items():
    if n in ("gaussianBlur", "glow"): continue
    source += '    if (!done && !strcmp(id, "%s")) { o = run(ow, oh, [&](Out d, uint2 g) { fx_%s(src, d, %su, g); }); done = true; }\n' % (n, n, "aux, " if k == 2 else "")
source += """    if (!done) return 3; FILE *f = fopen(a[6], "wb"); fwrite(o.px, 16, (unsigned long)o.w * o.h, f); fclose(f); return 0; }
"""
cpp, exe = out / "lab.cpp", out / "lab"
cpp.write_text(source)
r = subprocess.run([clang, "-std=c++17", "-O2", "-Xclang", "-cl-single-precision-constant", "-w", "-o", str(exe), str(cpp)], capture_output=True, text=True)
if r.returncode:
    sys.exit("shaders do not type-check:\n" + "\n".join(r.stderr.splitlines()[:80]))

W, H = 270, 480


def scene(dx=0):
    """A face-like subject, highlights, a colour ramp and texture, premultiplied."""
    y, x = np.mgrid[0:H, 0:W].astype(np.float32); u, v = (x + .5) / W, (y + .5) / H; xs = x - dx
    img = np.stack([.10 + .25 * v, .12 + .18 * (1 - v), .30 + .30 * (1 - v)], -1)
    img += (.05 * np.sin(xs * .35) * np.sin(y * .27))[..., None]
    skin = ((xs - 135) / 62) ** 2 + ((y - 190) / 84) ** 2 < 1
    img[skin] = np.array([.86, .62, .48]) * (.75 + .3 * (1 - ((y[skin] - 110) / 170)))[:, None]
    for ex in (112, 158): img[((xs - ex) / 10) ** 2 + ((y - 175) / 6) ** 2 < 1] = [.08, .06, .07]
    img[((xs - 135) / 24) ** 2 + ((y - 235) / 7) ** 2 < 1] = [.7, .15, .2]
    img[(abs(xs - 135) < 90) & (y > 285) & (y < 440)] = [.15, .3, .62]
    img[((xs - 215) ** 2 + (y - 70) ** 2) < 300] = [1, .97, .85]
    for i in range(6): img[((x - 25 - i * 44) ** 2 + (y - 455) ** 2) < 60] = [1, .4 + .1 * i, .2 + .13 * i]
    return np.concatenate([np.clip(img, 0, 1), np.ones((H, W, 1))], -1).astype(np.float32)


def shape():
    y, x = np.mgrid[0:H, 0:W].astype(np.float32); a = np.clip(70 - np.hypot(x - 135, y - 240), 0, 1)[..., None]
    return (np.concatenate([np.ones((H, W, 1)) * c for c in (1, .7, .2)] + [np.ones((H, W, 1))], -1) * a).astype(np.float32)


scene().tofile(out / "src.raw"); scene(-4).tofile(out / "before.raw"); shape().tofile(out / "shape.raw")
overrides = {"progress": .45}


def render(d):
    # Effects that come and go get several moments to show themselves.
    for t in ("1.37", "1.3", "2.71", "4.05", "6.6"):
        r = attempt(d, t)
        if not r[2].endswith("does nothing"): break
    return r


def attempt(d, time):
    alpha = d["id"] in ("dropShadow", "outline")
    p = [overrides.get(q["id"], q["default"]) * (W / 1080 if q["length"] else 1) for q in d["parameters"]]
    if d["id"] == "colorGrade": p[1], p[2], p[4] = .3, .3, .3
    if d["id"] == "motionTile": p[0] = 2
    if d["id"] == "colorWheels": p[2], p[6] = .1, 1.2
    if d["id"] == "colorMatch": p[0] = 1.3
    if d["id"] == "curves": p[1], p[3] = .15, .85
    if d["id"] == "channelMixer": p[0], p[2] = .2, .8
    if d["id"] == "chromaKey": p[0:3] = .15, .3, .62
    raw = out / (d["id"] + ".raw")
    r = subprocess.run([str(exe), d["id"], str(W), str(H), str(out / ("shape.raw" if alpha else "src.raw")), str(out / "before.raw"), str(raw), time, str(W / 1080)] + ["%.6f" % v for v in p], capture_output=True, text=True)
    if r.returncode: return d, None, "failed (%d) %s" % (r.returncode, r.stderr)
    k = 2 if d["id"] == "edgeUpscale" else 1
    img = np.fromfile(raw, np.float32).reshape(H * k, W * k, 4); raw.unlink()
    base = (shape() if alpha else scene()).repeat(k, 0).repeat(k, 1); note = r.stdout
    if not np.isfinite(img).all(): return d, img, note + "NaN"
    if np.abs(img - base).mean() < 4e-4: return d, img, note + "does nothing"
    if (img[..., :3] > img[..., 3:] + .5).any() and d["id"] != "deepBloom": note += "(over-bright) "
    if img[..., 3].min() < -1e-3 or img[..., 3].max() > 1.001: return d, img, note + "bad alpha"
    return d, img, note + "ok"


chosen = [d for d in catalog if not only or d["id"] in only]
with ThreadPoolExecutor(8) as pool: results = list(pool.map(render, chosen))
bad = [d["id"] for d, _, n in results if not n.endswith("ok")]
for d, _, n in results:
    if n != "ok": print(d["id"], n)
tile, cols = (180, 320), 10
for page in range(0, len(results), 40):
    part = results[page:page + 40]; sheet = Image.new("RGB", (cols * tile[0], ((len(part) + cols - 1) // cols) * (tile[1] + 16)), "#181820"); draw = ImageDraw.Draw(sheet)
    for i, (d, img, _) in enumerate(part):
        if img is None: continue
        g = np.indices(img.shape[:2]).sum(0) // 12 % 2 * .1 + .25; c = np.clip(np.nan_to_num(img[..., :3]) + (1 - np.clip(img[..., 3:], 0, 1)) * g[..., None], 0, 1)
        x, y = i % cols * tile[0], i // cols * (tile[1] + 16)
        sheet.paste(Image.fromarray((c * 255).astype(np.uint8)).resize(tile, Image.LANCZOS), (x, y + 16)); draw.text((x + 4, y + 2), d["id"], fill="white")
    sheet.save(out / f"sheet-{page // 40}.png")
print(f"{len(results) - len(bad)} of {len(results)} effects ok")
sys.exit(1 if bad else 0)
