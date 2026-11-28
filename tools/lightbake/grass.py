#!/usr/bin/env python3
"""Grass map for a level's grass floors (procedural surfaces, docs/stage3-grass-plan.md).

    python3 tools/lightbake/grass.py 03katarn [--cell 0.008]

The engine grows grass procedurally around the camera (a field of blades that repeats with the
camera, so it stays dense near the player at any size of field; std3D.c, default_v.glsl). This
bakes what it needs to know about the ground, top-down over the grass area: a float map with,
per cell (8 cm by default),
    R  ground height (world units, 1 unit is about 10 m), from the terrain skin's triangles where
       the face has one (hd/jkgm/lightmaps/<level>.jkls, the lumpy ground the player sees), else
       from the flat face
    G  how grassy (0..1): high everywhere on grass, highest where the grass texture is green,
       softened at the edges
    B  the world surface + 1 it belongs to (0 = no grass), for lighting by that face's light map
    A  the 1997 light there (0..1), for when light maps are off

Writes hd/jkgm/lightmaps/<level>.jklg (gitignored), little endian:
    char[4] "JKLG", u32 version (2), u32 world vertices, u32 width W, u32 height H,
    f32 origin x, origin y, cell size, u32 grass surfaces N, N x u32 surface index,
    W x H x 4 f32 (rows from origin y upward)
"""
import glob
import json
import os
import struct
import sys

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
GRASS = ("03fgrs02", "03fgrss", "03fgrdn")


def green_mask(mat):
    """How green each texel is (0..1), from the HD albedo, or None."""
    fs = sorted(glob.glob(os.path.join(ROOT, "hd", "jkgm", "materials", "*", mat + "@*albedo.png")))
    if not fs:
        return None
    a = np.asarray(Image.open(fs[0]).convert("RGB").resize((128, 128), Image.BILINEAR), float) / 255.0
    g = a[:, :, 1] - 0.5 * (a[:, :, 0] + a[:, :, 2])
    return np.clip((g - 0.01) / 0.1, 0.0, 1.0)


def read_skin(level):
    out = {}
    p = os.path.join(ROOT, "hd", "jkgm", "lightmaps", level + ".jkls")
    if not os.path.exists(p):
        return out
    with open(p, "rb") as f:
        if f.read(4) != b"JKLS":
            return out
        ver, nv, nrec = struct.unpack("<3I", f.read(12))
        for _ in range(nrec):
            s, nt = struct.unpack("<2I", f.read(8))
            out[s] = np.frombuffer(f.read(nt * 3 * 5 * 4), np.float32).reshape(nt, 3, 5).astype(float)
    return out


def face_tris(d, s):
    V = np.array(d["verts"], float)
    P = [np.r_[V[v], s["uv"][i]] for i, v in enumerate(s["v"])]
    return np.array([[P[0], P[i], P[i + 1]] for i in range(1, len(P) - 1)])


def blur(a, r):
    k = np.ones(2 * r + 1) / (2 * r + 1)
    a = np.apply_along_axis(lambda x: np.convolve(np.r_[[x[0]] * r, x, [x[-1]] * r], k, "valid"), 1, a)
    return np.apply_along_axis(lambda x: np.convolve(np.r_[[x[0]] * r, x, [x[-1]] * r], k, "valid"), 0, a)


def main():
    args = sys.argv[1:]
    level = args[0]
    cell = float(args[args.index("--cell") + 1]) if "--cell" in args else 0.008
    d = json.load(open(os.path.join(ROOT, "hd", "lightbake", level, "level.json")))
    skin = read_skin(level)
    surfs = [s for s in d["surfaces"] if s["mat"].lower() in GRASS and len(s["v"]) >= 3 and s["normal"][2] >= 0.5]
    if not surfs:
        print("GRASS: no grass faces in", level)
        return
    V = np.array(d["verts"], float)
    allp = np.concatenate([V[s["v"]] for s in surfs])
    x0, y0 = allp[:, 0].min() - 2 * cell, allp[:, 1].min() - 2 * cell
    W = int(np.ceil((allp[:, 0].max() - x0) / cell)) + 3
    H = int(np.ceil((allp[:, 1].max() - y0) / cell)) + 3
    Z = np.full((H, W), -1e9, np.float32)
    C = np.zeros((H, W), np.float32)
    S = np.zeros((H, W), np.float32)
    L = np.zeros((H, W), np.float32)
    masks = {}
    for s in surfs:
        m = s["mat"].lower()
        if m not in masks:
            masks[m] = green_mask(m)
        mask = masks[m]
        light = float(np.clip(np.mean(s["intensities"]) + s["extralight"], 0.0, 1.0)) if s["intensities"] else 0.5
        tris = skin[s["index"]] if s["index"] in skin else face_tris(d, s)
        for t in tris:
            P, UV = t[:, :3], t[:, 3:5]
            ix0 = max(int(np.floor((P[:, 0].min() - x0) / cell)), 0)
            ix1 = min(int(np.ceil((P[:, 0].max() - x0) / cell)), W - 1)
            iy0 = max(int(np.floor((P[:, 1].min() - y0) / cell)), 0)
            iy1 = min(int(np.ceil((P[:, 1].max() - y0) / cell)), H - 1)
            if ix1 < ix0 or iy1 < iy0:
                continue
            gx, gy = np.meshgrid(x0 + (np.arange(ix0, ix1 + 1) + 0.5) * cell, y0 + (np.arange(iy0, iy1 + 1) + 0.5) * cell)
            a, b, c = P[0, :2], P[1, :2], P[2, :2]
            den = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
            if abs(den) < 1e-12:
                continue
            w0 = ((b[1] - c[1]) * (gx - c[0]) + (c[0] - b[0]) * (gy - c[1])) / den
            w1 = ((c[1] - a[1]) * (gx - c[0]) + (a[0] - c[0]) * (gy - c[1])) / den
            w2 = 1 - w0 - w1
            inside = (w0 >= -1e-6) & (w1 >= -1e-6) & (w2 >= -1e-6)
            if not inside.any():
                continue
            z = w0 * P[0, 2] + w1 * P[1, 2] + w2 * P[2, 2]
            sub = (slice(iy0, iy1 + 1), slice(ix0, ix1 + 1))
            take = inside & (z > Z[sub])
            if not take.any():
                continue
            u = w0 * UV[0, 0] + w1 * UV[1, 0] + w2 * UV[2, 0]
            v = w0 * UV[0, 1] + w1 * UV[1, 1] + w2 * UV[2, 1]
            if mask is not None:
                n = mask.shape[0]
                g = mask[(np.floor(np.mod(v, 1.0) * n).astype(int)) % n, (np.floor(np.mod(u, 1.0) * n).astype(int)) % n]
            else:
                g = np.full(z.shape, 0.6)
            cov = np.clip(0.7 + 0.45 * g, 0.0, 1.0)            # lush everywhere, fullest on the green
            Z[sub][take] = z[take]
            C[sub][take] = cov[take]
            S[sub][take] = s["index"] + 1
            L[sub][take] = light
    has = S > 0
    C = np.clip(blur(C, 2), 0.0, 1.0) * has                    # soft edges, nothing off the grass
    Z[~has] = 0.0
    rgba = np.stack([Z, C, S, L], axis=-1).astype(np.float32)
    out = os.path.join(ROOT, "hd", "jkgm", "lightmaps", level + ".jklg")
    with open(out, "wb") as f:
        f.write(b"JKLG")
        f.write(struct.pack("<4I3fI", 2, len(d["verts"]), W, H, x0, y0, cell, len(surfs)))
        f.write(np.array([s["index"] for s in surfs], np.uint32).tobytes())
        f.write(rgba.tobytes())
    print("GRASS: %s, map %dx%d at %.1f cm (%.1f x %.1f m), %d grass faces (%d on the skin), %.1f%% grass, %.1f MB" % (
        os.path.relpath(out, ROOT), W, H, cell * 1000, W * cell * 10, H * cell * 10, len(surfs),
        sum(1 for s in surfs if s["index"] in skin), 100.0 * has.mean(), os.path.getsize(out) / 1e6))


if __name__ == "__main__":
    main()
