#!/usr/bin/env python3
"""Material maps for HD textures that have none (Stage 3: the wet, grimy look).

    python3 tools/material_maps.py [--check] [--limit N] [--characters]

The community upscale pack (hd/jkgm/materials/jk_neural_upscale_pack) has colour images only, so
wherever it is the texture in use, surfaces fall back to the engine's flat defaults (fairly rough,
no bumps). Texture God's packs (texturegod*) have real roughness/metal/AO and normal maps. This
learns how those relate to the colour image, from Texture God's own level textures (small
per-pixel gradient-boosted models on colour and local detail at two scales, plus each texture's
overall brightness and colour, which says a lot about whether it's metal), and makes maps for
every community-pack texture that Texture God doesn't replace:
    <name>.orm.png     R ambient occlusion, G roughness, B metalness (as Texture God's)
    <name>.normal.png  tangent-space normal, from a predicted height map, in Texture God's
                       convention (measured from its height/normal pairs)
and adds them to that pack's metadata.json (the original is kept as metadata.before_materials.json).
If Texture God later covers a texture, its maps take over (its packs load after this one).

--check trains, prints the held-out errors against a flat guess, and writes nothing.

--characters does the character pack (hd/jkgm/materials/characters) instead: every texture there
without maps. AO and height come from the same models; the rest follows Texture God's maps for
Kyle (the only character it has done): no metal, roughness around 0.45 for cloth and skin (0.3 for
armour and helmets, e.g. stormtrooper plastic), and slightly softer normals than on walls.
"""
import glob
import json
import os
import sys

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter
from sklearn.ensemble import HistGradientBoostingRegressor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAT = os.path.join(ROOT, "hd", "jkgm", "materials")
NEURAL = os.path.join(MAT, "jk_neural_upscale_pack")
WORK = 128           # training resolution
GEN = 256            # resolution the maps are predicted at (then scaled to the albedo's size)


def blur(a, r):
    return gaussian_filter(a.astype(np.float32), r, mode="wrap")   # textures tile


def features(rgb):
    """Per-pixel features (H, W, F) for an RGB image in 0..1 at WORK or GEN size."""
    s = rgb.shape[0] / 128.0
    lum = rgb @ np.array([0.2126, 0.7152, 0.0722], np.float32)
    sat = rgb.max(2) - rgb.min(2)
    b2, b8, b24 = blur(lum, 2 * s), blur(lum, 8 * s), blur(lum, 24 * s)
    var8 = np.sqrt(np.maximum(blur(lum * lum, 8 * s) - b8 * b8, 0.0))
    gy, gx = np.gradient(b2)
    g = np.sqrt(gx * gx + gy * gy) / max(s, 1e-3)
    glob_ = [np.full_like(lum, v) for v in (lum.mean(), sat.mean(), lum.std(), rgb[..., 0].mean() - rgb[..., 2].mean())]
    f = [rgb[..., 0], rgb[..., 1], rgb[..., 2], lum, sat, lum - b2, lum - b8, lum - b24, var8, g] + glob_
    return np.stack(f, -1).astype(np.float32)


def load(path, size, mode="RGB"):
    return np.asarray(Image.open(path).convert(mode).resize((size, size), Image.BILINEAR), np.float32) / 255.0


def training_set():
    X, Y, groups = [], [], []
    pairs = []   # (height, normal) for the normal convention
    gi = 0
    for p in sorted(glob.glob(os.path.join(MAT, "texturegod_levels*", "metadata.json"))):
        base = os.path.dirname(p)
        for e in json.load(open(p))["materials"]:
            if not all(k in e for k in ("albedo_map", "orm_map", "normal_map", "displacement_map")):
                continue
            try:
                a = load(os.path.join(base, e["albedo_map"]), WORK)
                o = load(os.path.join(base, e["orm_map"]), WORK)
                h = load(os.path.join(base, e["displacement_map"]), WORK, "L")
                n = load(os.path.join(base, e["normal_map"]), WORK)
            except Exception:
                continue
            f = features(a).reshape(-1, 14)
            idx = np.random.default_rng(gi).choice(len(f), 600, replace=False)
            hh = h - blur(h, 24)                                          # height detail, as the shader uses it
            X.append(f[idx])
            Y.append(np.stack([o[..., 0].ravel()[idx], o[..., 1].ravel()[idx], o[..., 2].ravel()[idx], hh.ravel()[idx]], -1))
            groups.append(np.full(len(idx), gi))
            if len(pairs) < 120:
                pairs.append((h, n))
            gi += 1
    return np.concatenate(X), np.concatenate(Y), np.concatenate(groups), pairs, gi


def normal_convention(pairs):
    """Sign and strength turning height gradients into Texture God's normals: n.x ~ sx*k*dh/dx."""
    gxs, gys, nxs, nys = [], [], [], []
    for h, n in pairs:
        gy, gx = np.gradient(blur(h, 1.0))
        gxs.append(gx.ravel()); gys.append(gy.ravel())
        nxs.append(n[..., 0].ravel() * 2 - 1); nys.append(n[..., 1].ravel() * 2 - 1)
    gx, gy, nx, ny = map(np.concatenate, (gxs, gys, nxs, nys))
    kx = float(np.dot(gx, nx) / np.dot(gx, gx))
    ky = float(np.dot(gy, ny) / np.dot(gy, gy))
    cx, cy = np.corrcoef(gx, nx)[0, 1], np.corrcoef(gy, ny)[0, 1]
    return kx, ky, cx, cy


def train(X, Y, groups, ntex):
    rng = np.random.default_rng(7)
    hold = set(rng.choice(ntex, max(1, ntex // 10), replace=False).tolist())
    te = np.isin(groups, list(hold))
    models = []
    names = ("AO", "roughness", "metalness", "height detail")
    for t in range(4):
        m = HistGradientBoostingRegressor(max_iter=250, learning_rate=0.08, max_leaf_nodes=48)
        m.fit(X[~te], Y[~te, t])
        pred = m.predict(X[te])
        mae = np.abs(pred - Y[te, t]).mean()
        base = np.abs(Y[~te, t].mean() - Y[te, t]).mean()
        print("  %-14s held-out error %.3f (a flat guess: %.3f)" % (names[t], mae, base))
        m.fit(X, Y[:, t])
        models.append(m)
    return models


def make_maps(albedo_path, models, conv, character=None):
    img = Image.open(albedo_path).convert("RGB")
    W, H = img.size
    a = np.asarray(img.resize((GEN, GEN), Image.BILINEAR), np.float32) / 255.0
    f = features(a).reshape(-1, 14)
    ao, rough, metal, hd = (np.clip(m.predict(f), -1, 1).reshape(GEN, GEN) for m in models)
    if character is not None:   # Kyle's maps: no metal, rough cloth and skin; glossier armour
        target = 0.30 if character else 0.45
        rough = target + (rough - rough.mean()) * 0.8
        metal = np.zeros_like(metal)
    orm = np.stack([np.clip(ao, 0, 1), np.clip(rough, 0.04, 1), np.clip(metal, 0, 1)], -1)
    kx, ky = conv[0], conv[1]
    if character is not None:
        kx, ky = kx * 0.7, ky * 0.7
    gy, gx = np.gradient(blur(hd, 0.7))
    s = GEN / float(WORK)                                         # gradients per pixel shrink at the larger size
    n = np.stack([kx * gx * s, ky * gy * s, np.ones_like(gx)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    to = lambda x: Image.fromarray(np.clip(x * 255 + 0.5, 0, 255).astype(np.uint8), "RGB").resize((W, H), Image.BICUBIC)
    return to(orm), to(n * 0.5 + 0.5)


def main():
    args = sys.argv[1:]
    check = "--check" in args
    limit = int(args[args.index("--limit") + 1]) if "--limit" in args else 0
    print("training on Texture God's level textures...")
    X, Y, groups, pairs, ntex = training_set()
    print("  %d textures, %d samples" % (ntex, len(X)))
    conv = normal_convention(pairs)
    print("  normal convention: n.x = %.2f * dh/dx, n.y = %.2f * dh/dy (rows down); correlations %.2f, %.2f" % conv)
    models = train(X, Y, groups, ntex)
    if check:
        return
    if "--characters" in args:
        pack = os.path.join(MAT, "characters")
        meta_path = os.path.join(pack, "metadata.json")
        backup = os.path.join(pack, "metadata.before_materials.json")
        if not os.path.exists(backup):
            with open(backup, "w") as f:
                f.write(open(meta_path).read())
        meta = json.load(open(backup))
        made = 0
        for e in meta["materials"]:
            if "orm_map" in e:
                continue
            stem = os.path.splitext(e["albedo_map"])[0]
            for suffix in ("_albedo", ".albedo"):
                if stem.endswith(suffix):
                    stem = stem[: -len(suffix)]
            hard = any(k in e["name"].lower() for k in ("armor", "armour", "helmet"))
            orm, nrm = make_maps(os.path.join(pack, e["albedo_map"]), models, conv, character=hard)
            orm.save(os.path.join(pack, stem + "_orm.png"))
            nrm.save(os.path.join(pack, stem + "_normal.png"))
            e["orm_map"] = stem + "_orm.png"
            e["normal_map"] = stem + "_normal.png"
            made += 1
        with open(meta_path, "w") as f:
            json.dump(meta, f, indent=2)
        print("MATERIALS: %d character textures given roughness/AO and normal maps in %s" % (made, os.path.relpath(pack, ROOT)))
        return
    tg = set()
    for p in glob.glob(os.path.join(MAT, "texturegod*", "metadata.json")):
        for e in json.load(open(p))["materials"]:
            tg.update(x if isinstance(x, str) else json.dumps(x) for x in e.get("replaces_signatures", []))
    meta_path = os.path.join(NEURAL, "metadata.json")
    backup = os.path.join(NEURAL, "metadata.before_materials.json")
    if not os.path.exists(backup):
        with open(backup, "w") as f:
            f.write(open(meta_path).read())
    meta = json.load(open(backup))
    made = 0
    for e in meta["materials"]:
        if "orm_map" in e or any((x if isinstance(x, str) else json.dumps(x)) in tg for x in e.get("replaces_signatures", [])):
            continue
        if limit and made >= limit:
            break
        stem = e["albedo_map"][: -len(".albedo.png")] if e["albedo_map"].endswith(".albedo.png") else os.path.splitext(e["albedo_map"])[0]
        orm, nrm = make_maps(os.path.join(NEURAL, e["albedo_map"]), models, conv)
        orm.save(os.path.join(NEURAL, stem + ".orm.png"))
        nrm.save(os.path.join(NEURAL, stem + ".normal.png"))
        e["orm_map"] = stem + ".orm.png"
        e["normal_map"] = stem + ".normal.png"
        made += 1
        if made % 100 == 0:
            print("  %d made" % made)
    with open(meta_path, "w") as f:
        json.dump(meta, f, indent=2)
    print("MATERIALS: %d textures given roughness/metal/AO and normal maps in %s" % (made, os.path.relpath(NEURAL, ROOT)))


if __name__ == "__main__":
    main()
