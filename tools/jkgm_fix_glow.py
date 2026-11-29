#!/usr/bin/env python3
"""Drop glow maps that are just the colour texture again, on models.

    python3 tools/jkgm_fix_glow.py hd/jkgm/materials [--dry-run]

Some entries in the rebuilt community packs (tools/jkgm_rebuild.py) carry an emissive map that
is the albedo image itself (correlation ~1 and bright over a large area), so the whole model
glows: the Kaerobani shuttle's hull went white, likewise R5's body, the medical droid and some
crates. Level signs and screens can legitimately glow all over, so only model textures
(names with "3do") are fixed: their emissive map and factor are removed from metadata.json
(the original is kept as metadata.before_glowfix.json once).
"""
import json
import os
import sys

import numpy as np
from PIL import Image


def gray(path):
    return np.asarray(Image.open(path).convert("L").resize((64, 64)), float)


def main():
    root = sys.argv[1]
    dry = "--dry-run" in sys.argv
    total = 0
    for pack in sorted(os.listdir(root)):
        meta_path = os.path.join(root, pack, "metadata.json")
        if not os.path.exists(meta_path):
            continue
        meta = json.load(open(meta_path))
        fixed = []
        for e in meta["materials"]:
            em = e.get("emissive_map")
            if not em or "3do" not in e.get("name", "") or "albedo_map" not in e:
                continue
            ep, ap = os.path.join(root, pack, em), os.path.join(root, pack, e["albedo_map"])
            if not (os.path.exists(ep) and os.path.exists(ap)):
                continue
            g, a = gray(ep), gray(ap)
            if (g > 100).mean() > 0.3 and np.corrcoef(g.ravel(), a.ravel())[0, 1] > 0.95:
                fixed.append(e["name"])
                if not dry:
                    e.pop("emissive_map", None)
                    e.pop("emissive_factor", None)
        if fixed:
            total += len(fixed)
            print("%s: %d glow maps dropped: %s" % (pack, len(fixed), ", ".join(fixed)))
            if not dry:
                backup = os.path.join(root, pack, "metadata.before_glowfix.json")
                if not os.path.exists(backup):
                    with open(backup, "w") as f:
                        f.write(open(meta_path).read())
                json.dump(meta, open(meta_path, "w"), indent=2)
    print("GLOWFIX: %d entries%s" % (total, " (dry run)" if dry else ""))


if __name__ == "__main__":
    main()
