#!/usr/bin/env python3
"""Fine meshes for the water faces, so the water can move in 3D (procedural water).

    python3 tools/lightbake/water_mesh.py LEVEL [LEVEL ...] [--edge 0.03] [--tris 400000]
    python3 tools/lightbake/water_mesh.py --all

The 1997 water is a few big flat faces. This cuts each water face (the same texture names as
the engine's procedural water table, std3D_SurfaceFxForName) into small triangles, watertight
across neighbouring faces (the terrain skin's subdivision, tools/lightbake/terrain_skin.py), and
leaves them flat: the engine's vertex shader lifts them with the swell every frame. Triangles
are --edge long (30 cm) unless that would pass --tris for the level, then longer (big lakes);
the swell's waves are 3-6 m long, so even 1.5 m triangles carry it smoothly. Collision
stays on the original faces. Reads hd/lightbake/<level>/level.json and writes
hd/jkgm/lightmaps/<level>.jklw (little endian), the skin file layout:
    char[4] "JKLW", u32 version (1), u32 world vertex count (checked against the level),
    u32 surface count S, then S x { u32 surface, u32 triangles T, T x 3 x f32 x, y, z, u, v }
"""
import json
import os
import re
import struct
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import terrain_skin as ts  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(HERE))
WATER = re.compile(r"^(00fwater|00fgwat|13fwater)", re.I)   # keep in step with std3D_aSurfaceFx


CALM = 0.12   # units (1.2 m) from the edge to full swell


def edge_weight(P, T, calm):
    """0 at boundary vertices of the mesh, rising smoothly to 1 at `calm` units inside."""
    from collections import Counter
    edges = Counter()
    for t in T:
        for k in range(3):
            a, b = int(t[k]), int(t[(k + 1) % 3])
            edges[(a, b) if a < b else (b, a)] += 1
    bnd = np.array([e for e, n in edges.items() if n == 1])
    if not len(bnd):
        return np.ones(len(P))
    A, B = P[bnd[:, 0]], P[bnd[:, 1]]
    dist = np.full(len(P), 1e9)
    E = B - A
    L2 = np.maximum((E * E).sum(1), 1e-12)
    for i in range(0, len(P), 512):       # distance from each vertex to the nearest boundary edge
        Q = P[i:i + 512]
        t = np.clip(((Q[:, None, :] - A[None]) * E[None]).sum(2) / L2[None], 0, 1)
        D = Q[:, None, :] - (A[None] + t[..., None] * E[None])
        dist[i:i + 512] = np.sqrt((D * D).sum(2).min(1))
    x = np.clip(dist / calm, 0, 1)
    return x * x * (3 - 2 * x)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    edge0 = ts.arg("--edge", 0.03)
    budget = ts.arg("--tris", 400000, int)
    if "--all" in sys.argv:
        args = sorted(d for d in os.listdir(os.path.join(ROOT, "hd", "lightbake"))
                      if "," not in d and os.path.exists(os.path.join(ROOT, "hd", "lightbake", d, "level.json")))
    for opt in ("--edge", "--tris"):
        if opt in sys.argv:
            args = [a for a in args if a != sys.argv[sys.argv.index(opt) + 1]]
    for level in args:
        d = json.load(open(os.path.join(ROOT, "hd", "lightbake", level, "level.json")))
        surfs = [s for s in d["surfaces"] if not s["sky"] and len(s["v"]) >= 3 and WATER.search(s["mat"])]
        out = os.path.join(ROOT, "hd", "jkgm", "lightmaps", level + ".jklw")
        if not surfs:
            if os.path.exists(out):
                os.remove(out)
            continue
        P, T, UV, S = ts.build_mesh(d, surfs)
        area = 0.5 * np.linalg.norm(np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]]), axis=1).sum()
        # Bisection leaves triangles averaging about a quarter of max_edge squared.
        edge = max(edge0, float(np.sqrt(area / (budget * 0.25))))
        P, T, UV, S = ts.subdivide(P, T, UV, S, edge)
        # The swell is calmed near the water's edge (banks and walls), or it would dip below them
        # and open a gap. u = 0 at the edge rising to 1 at CALM units in (the texture UVs aren't
        # needed: the shader only uses the texture's average colour); v = 0.
        W = edge_weight(P, T, CALM)
        UV = np.zeros((len(T), 3, 2))
        UV[:, :, 0] = W[T]
        ids = np.unique(S)
        order = np.argsort(S, kind="stable")
        with open(out, "wb") as f:
            f.write(b"JKLW")
            f.write(struct.pack("<3I", 1, len(d["verts"]), len(ids)))
            for si in ids:
                sel = order[S[order] == si]
                f.write(struct.pack("<2I", int(si), len(sel)))
                f.write(np.concatenate([P[T[sel]], UV[sel]], 2).astype("<f4").tobytes())
        print("%-14s %3d water faces, %6.1f sq units, edge %.3f -> %7d triangles, %.1f MB"
              % (level, len(surfs), area, edge, len(T), os.path.getsize(out) / 1e6))


if __name__ == "__main__":
    main()
