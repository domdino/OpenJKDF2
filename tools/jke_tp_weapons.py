#!/usr/bin/env python3
"""Third-person and pickup weapons from JK Enhanced (the guns Kyle holds, and on the floor).

JKE's held guns (<w>g.3do) and pickups (<w>p.3do) are drop-in replacements for the 1997
ones at 5-20x the polygons, with no hand in them (the 1997 held guns carried a low-poly hand,
stripped by tools/strip_weapon_hands.py), so they go in as they are. This collects them and
the textures they use into hd/models_ja/tp_jke/ (installed by scripts/install_cast.sh tp_jke,
after the cast so they win over the handless 1997 guns). Their HD textures come from
Texture God by name (texturegod_weapons and texturegod_weapons_tp packs).

    python3 tools/jke_tp_weapons.py        (needs tools/jke_extract.py run first)
"""
import glob
import os
import shutil
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jk3do  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "hd", "models_src", "jke")
OUT = os.path.join(ROOT, "hd", "models_ja", "tp_jke")
WEAPONS = ["bry", "str", "bow", "rpt", "rld", "con", "seq", "det"]


def main():
    mats = {os.path.basename(p).lower(): p for p in glob.glob(os.path.join(SRC, "mat", "*"))}
    os.makedirs(os.path.join(OUT, "mat"), exist_ok=True)
    need = set()
    for w in WEAPONS:
        for kind in "gp":
            name = "%s%s.3do" % (w, kind)
            path = os.path.join(SRC, "3do", name)
            if not os.path.exists(path):
                print("missing", name)
                continue
            m = jk3do.load(path)
            need.update(x.lower() for x in m.materials)
            shutil.copy2(path, os.path.join(OUT, name))
            print("%-9s %s" % (name, " ".join(m.materials)))
    for n in sorted(need):
        if n not in mats:
            print("texture not in JKE:", n)
            continue
        shutil.copy2(mats[n], os.path.join(OUT, "mat", n))
    print("wrote %s (%d textures)" % (os.path.relpath(OUT, ROOT), len(need)))


if __name__ == "__main__":
    main()
