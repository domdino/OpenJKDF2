#!/bin/sh
# Mysteries of the Sith HD textures from the JKM Remastered 3.0 texture installer
# (USEFUL STUFF/JKMRemastered_3.0/JKMTexturepack3.0.exe), without running it.
# Adds hd/jkgm/materials/motsnup (the MotS Neural Upscale pack); the installer's copy of the
# Jedi Knight pack is left out, ours is already there. Everything lands in hd/ (gitignored).
#
# Usage: scripts/build_hd_pack_mots.sh INSTALLER.exe
# Same steps as scripts/build_hd_pack.sh: 7-Zip splits the installer into chunks, bzip2 and
# zlib chunks are unpacked, the originals are extracted from MotS's .goo archives
# (hd/extracted_mots), the unnamed PNGs are matched to the pack's entries, and the matches
# get the engine's hashes under MotS's own palettes.
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
EXE="$1"
[ -f "$EXE" ] || { sed -n 2,12p "$0"; exit 1; }
command -v 7zz >/dev/null || { echo "7zz not found: brew install sevenzip"; exit 1; }
RAW="$ROOT/hd/_mots_raw"; STAGE="$ROOT/hd/_mots_stage"
rm -rf "$RAW" "$STAGE"; mkdir -p "$RAW/z"
echo "Splitting installer..."
7zz x -t# -y -o"$RAW" "$EXE" > /dev/null || true
for f in "$RAW"/*.bz2; do bunzip2 -q "$f" 2>/dev/null || true; done
python3 -I - "$RAW" <<'PY'
import os, sys, zlib
d = sys.argv[1]
for name in os.listdir(d):
    p = os.path.join(d, name)
    if os.path.isfile(p):
        data = open(p, "rb").read()
        if data[:3] == b"\x01\x78\xda":
            try:
                open(os.path.join(d, "z", name), "wb").write(zlib.decompress(data[1:]))
            except zlib.error:
                pass
PY
echo "Extracting MotS's original textures..."
python3 -I "$ROOT/tools/mat_extract.py" --game "$ROOT/gamedata/mots" --out "$ROOT/hd/extracted_mots"
echo "Matching HD textures..."
python3 -I "$ROOT/tools/jkgm_rebuild.py" "$RAW" "$RAW/z" --extracted "$ROOT/hd/extracted_mots" --out "$STAGE" --name-match
mkdir -p "$STAGE/sig" && mv "$STAGE/motsnup" "$STAGE/sig/"
python3 -I "$ROOT/tools/jkgm_signatures.py" "$STAGE/sig" --game "$ROOT/gamedata/mots"
rm -rf "$ROOT/hd/jkgm/materials/motsnup"
mv "$STAGE/sig/motsnup" "$ROOT/hd/jkgm/materials/motsnup"
python3 -I "$ROOT/tools/jkgm_fix_glow.py" "$ROOT/hd/jkgm/materials"   # glow maps that are the colour map again
python3 -I "$ROOT/tools/jkgm_fix_stars.py" "$ROOT/hd/jkgm/materials/motsnup" "$ROOT/hd/extracted_mots"   # starfields the upscale shrank away
rm -rf "$RAW" "$STAGE"
echo "Done: hd/jkgm/materials/motsnup"
