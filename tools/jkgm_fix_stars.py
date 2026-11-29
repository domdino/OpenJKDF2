#!/usr/bin/env python3
"""Starfields that the upscale pack shrank away.

    python3 tools/jkgm_fix_stars.py hd/jkgm/materials/motsnup hd/extracted_mots

A starfield texture is black with one-texel stars. The neural upscale keeps each star one texel
wide at 4x the resolution, so a star covers a sixteenth of the area it did, and once the GPU picks
a smaller mip for the sky most stars average away (s4l1, measured on the same view: 75 star pixels
with the 1998 texture, 10 with the HD one). A starfield is dots on black, so an upscale gains
nothing; this drops the entries whose original is a starfield (nearly black, a few bright texels)
so the engine draws the 1998 texture. (The fog over skies was the other half: fog_f.glsl.)

The original metadata is kept as metadata.before_starfix.json. Re-running is safe.
"""
import json
import os
import sys

import numpy as np
from PIL import Image


def original_for(name, extracted):
    base = name.split(".mat.", 1)[-1]
    for cand in (base + ".png", base + ".cel0.png"):
        p = os.path.join(extracted, cand)
        if os.path.exists(p):
            return p
    return None


def is_starfield(a):
    lum = a.max(2)
    bright = (lum > 40).mean()
    return a.mean() < 5.0 and 0.0 < bright < 0.02


def main():
    pack, extracted = sys.argv[1], sys.argv[2]
    meta_path = os.path.join(pack, "metadata.json")
    backup = os.path.join(pack, "metadata.before_starfix.json")
    if not os.path.exists(backup):
        with open(backup, "w") as f:
            f.write(open(meta_path).read())
    meta = json.load(open(meta_path))
    keep, dropped = [], 0
    for e in meta["materials"]:
        src = original_for(e["name"], extracted)
        if src and is_starfield(np.asarray(Image.open(src).convert("RGB"), np.float32)):
            dropped += 1
            print("  %s: starfield, the original is used" % e["name"])
            continue
        keep.append(e)
    meta["materials"] = keep
    with open(meta_path, "w") as f:
        json.dump(meta, f, indent=2)
    print("STARS: %d starfield textures left to the originals in %s" % (dropped, pack))


if __name__ == "__main__":
    main()
