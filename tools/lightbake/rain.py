#!/usr/bin/env python3
"""Shelter map for rain (procedural surfaces, docs/stage3-grass-plan.md).

    python3 tools/lightbake/rain.py 17asarris [--cell 0.03]

Rain is drawn as a field of falling streaks around the camera (std3D.c, rain_v.glsl). A drop only
shows where nothing solid is above it, so this bakes, top-down over the whole level, the height of
the highest solid surface at each spot (roofs, overhangs, bridges, floors; not sky ceilings, not
see-through faces, not the openings between sectors, which the light bake export leaves out). A
drop at height z shows if z is above that, so it rains in the open, stops under roofs and indoors,
and drops below the ground aren't drawn. The same height is where splashes land. Roof edges are
grown by a cell so rain doesn't leak in under the eaves.

Writes hd/jkgm/lightmaps/<level>.jkrn (gitignored), little endian:
    char[4] "JKRN", u32 version (1), u32 world vertices, u32 width W, u32 height H,
    f32 origin x, origin y, cell size, then W x H f32 heights (rows from origin y upward; -100
    where there's nothing)
"""
import json
import os
import struct
import sys

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def main():
    args = sys.argv[1:]
    level = args[0]
    cell = float(args[args.index("--cell") + 1]) if "--cell" in args else 0.03
    d = json.load(open(os.path.join(ROOT, "hd", "lightbake", level, "level.json")))
    V = np.array(d["verts"], float)
    surfs = [s for s in d["surfaces"] if not s.get("sky") and not s.get("alpha") and len(s["v"]) >= 3]
    x0, y0 = V[:, 0].min() - 2 * cell, V[:, 1].min() - 2 * cell
    W = int(np.ceil((V[:, 0].max() - x0) / cell)) + 3
    H = int(np.ceil((V[:, 1].max() - y0) / cell)) + 3
    Z = np.full((H, W), -100.0, np.float32)
    for s in surfs:
        P = V[s["v"]]
        for i in range(1, len(P) - 1):
            t = np.array([P[0], P[i], P[i + 1]])
            ix0 = max(int(np.floor((t[:, 0].min() - x0) / cell)), 0)
            ix1 = min(int(np.ceil((t[:, 0].max() - x0) / cell)), W - 1)
            iy0 = max(int(np.floor((t[:, 1].min() - y0) / cell)), 0)
            iy1 = min(int(np.ceil((t[:, 1].max() - y0) / cell)), H - 1)
            a, b, c = t[0, :2], t[1, :2], t[2, :2]
            den = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
            if abs(den) < 1e-10 or ix1 < ix0 or iy1 < iy0:
                continue                                        # vertical faces cover nothing from above
            gx, gy = np.meshgrid(x0 + (np.arange(ix0, ix1 + 1) + 0.5) * cell, y0 + (np.arange(iy0, iy1 + 1) + 0.5) * cell)
            w0 = ((b[1] - c[1]) * (gx - c[0]) + (c[0] - b[0]) * (gy - c[1])) / den
            w1 = ((c[1] - a[1]) * (gx - c[0]) + (a[0] - c[0]) * (gy - c[1])) / den
            w2 = 1 - w0 - w1
            inside = (w0 >= -1e-6) & (w1 >= -1e-6) & (w2 >= -1e-6)
            if not inside.any():
                continue
            z = (w0 * t[0, 2] + w1 * t[1, 2] + w2 * t[2, 2]).astype(np.float32)
            sub = (slice(iy0, iy1 + 1), slice(ix0, ix1 + 1))
            Z[sub] = np.where(inside, np.maximum(Z[sub], z), Z[sub])
    # grow roofs (and everything) by one cell, so the eaves keep rain off what's just under them
    g = Z.copy()
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            g = np.maximum(g, np.roll(np.roll(Z, dy, 0), dx, 1))
    out = os.path.join(ROOT, "hd", "jkgm", "lightmaps", level + ".jkrn")
    with open(out, "wb") as f:
        f.write(b"JKRN")
        f.write(struct.pack("<4I3f", 1, len(d["verts"]), W, H, x0, y0, cell))
        f.write(g.astype(np.float32).tobytes())
    print("RAIN: %s, %dx%d at %.0f cm (%.0f x %.0f m), %d solid faces, %.1f MB" % (
        os.path.relpath(out, ROOT), W, H, cell * 1000, W * cell * 10, H * cell * 10, len(surfs), os.path.getsize(out) / 1e6))


if __name__ == "__main__":
    main()
