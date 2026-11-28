#!/usr/bin/env python3
"""Grass blades for a level's grass floors (procedural surfaces, docs/stage3-grass-plan.md).

    python3 tools/lightbake/grass.py 03katarn [--density 30000] [--max 160000] [--seed 1]

Scatters short tapered blades over every face whose material is grass (GRASS below), on the
terrain skin's triangles where the face has one (hd/jkgm/lightmaps/<level>.jkls, so the roots sit
on the lumpy ground the player sees) and on the flat face otherwise. Density follows the green in
the grass texture (the HD albedo when there is one), so blades grow in the green patches and thin
out over bare earth, with a little clumping noise on top.

Writes hd/jkgm/lightmaps/<level>.jklg (gitignored), the skin sidecar layout:
    char[4] "JKLG", u32 version (1), u32 world vertices, u32 records
    per record: u32 world surface, u32 triangles, then triangles x 3 vertices x 10 f32:
        root x y z     the blade's root (world units, 1 unit is about 10 m)
        u v            the ground's texture coordinate at the root (the blade takes its colour)
        dx dy dz       this corner's offset from the root, unbent
        rank           the blade's random rank (0..1), sorted ascending within each face: the
                       engine draws a prefix (fewer blades on far faces) and shrinks blades whose
                       rank is near the cut-off, so density falls with distance without popping.
                       It's also the blade's wind phase.
        h              height along the blade (0 root, 1 tip), for bending and shading
The engine draws them with the face (u_worldSpace 3), lit by the face's light map, and bends them
in the wind in the vertex shader.
"""
import glob
import json
import math
import os
import struct
import sys

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
GRASS = ("03fgrs02", "03fgrss", "03fgrdn")

BLADE_H = (0.008, 0.02)      # height range (units): 8-20 cm
BLADE_W = 0.0014             # base width (units): about 1.4 cm, stylised and wider than real
TUFT = 3                     # blades per root, fanned out: reads as clumps of grass
NF = 10


def green_mask(mat):
    """How grassy each texel is (0..1), from the HD albedo, or None (then density is uniform)."""
    fs = sorted(glob.glob(os.path.join(ROOT, "hd", "jkgm", "materials", "*", mat + "@*albedo.png")))
    if not fs:
        return None
    a = np.asarray(Image.open(fs[0]).convert("RGB").resize((256, 256), Image.BILINEAR), float) / 255.0
    g = a[:, :, 1] - 0.5 * (a[:, :, 0] + a[:, :, 2])          # green over the other two
    m = np.clip((g - 0.02) / 0.12, 0.0, 1.0)
    # soften so blades fill patches rather than single texels
    k = np.ones(5) / 5.0
    m = np.apply_along_axis(lambda r: np.convolve(np.r_[r[-2:], r, r[:2]], k, "valid"), 1, m)
    m = np.apply_along_axis(lambda c: np.convolve(np.r_[c[-2:], c, c[:2]], k, "valid"), 0, m)
    return np.clip(m * 1.6, 0.0, 1.0)


def mask_at(mask, uv):
    if mask is None:
        return np.ones(len(uv))
    n = mask.shape[0]
    x = (np.floor(np.mod(uv[:, 0], 1.0) * n).astype(int)) % n
    y = (np.floor(np.mod(uv[:, 1], 1.0) * n).astype(int)) % n
    return mask[y, x]


def read_skin(level):
    """World surface -> (N, 3, 5) skin triangles (x y z u v), from the terrain skin sidecar."""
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


def blade(rng, root, up, uv, rank):
    """One blade: 3 triangles (base quad split in two, then the tip), as 9 vertex rows."""
    h = rng.uniform(*BLADE_H)
    w = BLADE_W * rng.uniform(0.7, 1.3)
    yaw = rng.uniform(0, 2 * math.pi)
    # a frame on the ground: side (across the blade) and fwd (the way it leans)
    t = np.cross(up, [1.0, 0.0, 0.0])
    if np.linalg.norm(t) < 0.1:
        t = np.cross(up, [0.0, 1.0, 0.0])
    t /= np.linalg.norm(t)
    b = np.cross(up, t)
    side = math.cos(yaw) * t + math.sin(yaw) * b
    fwd = np.cross(up, side)
    lean = rng.uniform(0.05, 0.45) * h                       # tips droop forward a little
    up = up + rng.normal(0, 0.12, 3)
    up /= np.linalg.norm(up)
    mid_h = 0.55
    pts = {
        "bl": (-0.5 * w * side, 0.0),
        "br": (0.5 * w * side, 0.0),
        "ml": (-0.32 * w * side + up * h * mid_h + fwd * lean * mid_h * mid_h, mid_h),
        "mr": (0.32 * w * side + up * h * mid_h + fwd * lean * mid_h * mid_h, mid_h),
        "tp": (up * h + fwd * lean, 1.0),
    }
    phase = rank
    rows = []
    for tri in (("bl", "br", "mr"), ("bl", "mr", "ml"), ("ml", "mr", "tp")):
        for k in tri:
            off, hf = pts[k]
            rows.append([root[0], root[1], root[2], uv[0], uv[1], off[0], off[1], off[2], phase, hf])
    return rows


def main():
    args = sys.argv[1:]
    level = args[0]
    opt = lambda k, dflt: type(dflt)(args[args.index(k) + 1]) if k in args else dflt
    density = opt("--density", 15000.0)      # tufts per square unit at full green (150 per m2, 3 blades each)
    cap = opt("--max", 220000)               # tufts
    rng = np.random.default_rng(opt("--seed", 1))

    d = json.load(open(os.path.join(ROOT, "hd", "lightbake", level, "level.json")))
    skin = read_skin(level)
    masks = {}
    surfs = [s for s in d["surfaces"] if s["mat"].lower() in GRASS and len(s["v"]) >= 3]
    # Pass 1: every candidate root, with its acceptance weight.
    cands = []
    for s in surfs:
        if s["normal"][2] < 0.5:                              # floors and gentle slopes only
            continue
        m = s["mat"].lower()
        if m not in masks:
            masks[m] = green_mask(m)
        tris = skin[s["index"]] if s["index"] in skin else face_tris(d, s)
        P, UV = tris[:, :, :3], tris[:, :, 3:5]
        area = 0.5 * np.linalg.norm(np.cross(P[:, 1] - P[:, 0], P[:, 2] - P[:, 0]), axis=1)
        n = rng.poisson(area * density)
        for ti in np.nonzero(n)[0]:
            r1, r2 = rng.uniform(size=(2, n[ti]))
            sq = np.sqrt(r1)
            wa, wb, wc = 1 - sq, sq * (1 - r2), sq * r2
            pos = wa[:, None] * P[ti, 0] + wb[:, None] * P[ti, 1] + wc[:, None] * P[ti, 2]
            uv = wa[:, None] * UV[ti, 0] + wb[:, None] * UV[ti, 1] + wc[:, None] * UV[ti, 2]
            nrm = np.cross(P[ti, 1] - P[ti, 0], P[ti, 2] - P[ti, 0])
            nrm = nrm / max(np.linalg.norm(nrm), 1e-9)
            if nrm[2] < 0:
                nrm = -nrm
            # clumps: a slow noise in world space, so blades gather in tufts
            clump = 0.55 + 0.45 * np.sin(pos[:, 0] * 211.0 + np.sin(pos[:, 1] * 173.0) * 2.0) * np.sin(pos[:, 1] * 197.0 + 1.3)
            wgt = mask_at(masks[m], uv) * np.clip(clump, 0.0, 1.0)
            for k in range(len(pos)):
                cands.append((s["index"], pos[k], uv[k], nrm, wgt[k]))
    keep = [c for c in cands if rng.uniform() < c[4]]
    if len(keep) > cap:
        idx = rng.choice(len(keep), cap, replace=False)
        keep = [keep[i] for i in sorted(idx)]
    by_surf = {}
    for si, pos, uv, nrm, _ in keep:
        by_surf.setdefault(si, []).append((pos, uv, nrm))
    for si in by_surf:
        ranks = np.sort(rng.uniform(size=len(by_surf[si])))
        rows = []
        for (pos, uv, nrm), r in zip(by_surf[si], ranks):
            for k in range(TUFT):   # a tuft: blades around one root, sharing its rank
                jit = rng.normal(0, 0.0008, 3) * np.array([1.0, 1.0, 0.0])
                rows.extend(blade(rng, pos + jit, nrm, uv, r))
        by_surf[si] = rows
    out = os.path.join(ROOT, "hd", "jkgm", "lightmaps", level + ".jklg")
    with open(out, "wb") as f:
        f.write(b"JKLG")
        f.write(struct.pack("<3I", 1, len(d["verts"]), len(by_surf)))
        for si in sorted(by_surf):
            a = np.array(by_surf[si], np.float32)
            f.write(struct.pack("<2I", si, len(a) // 3))
            f.write(a.tobytes())
    print("GRASS: %s, %d tufts of " + str(TUFT) + " blades on %d faces (%d candidates, %d on skin), %.1f MB" % (
        os.path.relpath(out, ROOT), len(keep), len(by_surf), len(cands),
        sum(1 for s in by_surf if s in skin), os.path.getsize(out) / 1e6))


if __name__ == "__main__":
    main()
