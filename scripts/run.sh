#!/bin/sh
# Launch Jedi Knight (OpenJKDF2) with the game data in gamedata/jk1.
#
# Usage: scripts/run.sh              play Jedi Knight
#        scripts/run.sh mots         play Mysteries of the Sith (data in gamedata/mots)
#        scripts/run.sh -- <args>    pass extra engine arguments, e.g.
#          scripts/run.sh -- -autostart -sp -episode JK1 -map 01narshadda.jkl
#
# Engine log goes to the terminal and to logs/last_run.log.
set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/OpenJKDF2.app/Contents/MacOS/openjkdf2-64"

if [ ! -x "$BIN" ]; then
    echo "No build found at OpenJKDF2.app. Run scripts/build.sh first."
    exit 1
fi

GAME="jk1"
if [ "$1" = "mots" ]; then
    GAME="mots"
    shift
fi
[ "$1" = "--" ] && shift

mkdir -p "$ROOT/logs"

if [ "$GAME" = "mots" ]; then
    if [ ! -d "$ROOT/gamedata/mots" ]; then
        echo "No Mysteries of the Sith data in gamedata/mots yet."
        exit 1
    fi
    export OPENJKMOTS_ROOT="$ROOT/gamedata/mots"
    set -- -motsCompat "$@"
    # Same remaster extras as Jedi Knight: grading LUTs, HD texture packs (they only replace
    # textures whose palette-aware signature matches, so Jedi Knight's packs are safe here) and HD cutscenes.
    [ -e "$ROOT/gamedata/mots/grade" ] || ln -s "$ROOT/grade" "$ROOT/gamedata/mots/grade"
    [ -d "$ROOT/hd/jkgm" ] && [ ! -e "$ROOT/gamedata/mots/jkgm" ] && ln -s "$ROOT/hd/jkgm" "$ROOT/gamedata/mots/jkgm"
    mkdir -p "$ROOT/hd/video_mots"
    [ ! -e "$ROOT/gamedata/mots/hdvideo" ] && ln -s "$ROOT/hd/video_mots" "$ROOT/gamedata/mots/hdvideo"
else
    if [ ! -f "$ROOT/gamedata/jk1/Resource/JK_.CD" ] && [ ! -f "$ROOT/gamedata/jk1/resource/jk_.cd" ]; then
        echo "No Jedi Knight data in gamedata/jk1 (expected Resource/JK_.CD)."
        exit 1
    fi
    export OPENJKDF2_ROOT="$ROOT/gamedata/jk1"
    # Colour grading LUTs live in the repo (grade/); the engine looks for them in the data folder.
    [ -e "$ROOT/gamedata/jk1/grade" ] || ln -s "$ROOT/grade" "$ROOT/gamedata/jk1/grade"
    # HD texture packs (hd/jkgm, built by scripts/build_hd_pack.sh) load from <data>/jkgm.
    [ -d "$ROOT/hd/jkgm" ] && [ ! -e "$ROOT/gamedata/jk1/jkgm" ] && ln -s "$ROOT/hd/jkgm" "$ROOT/gamedata/jk1/jkgm"
    # Fog volumes placed in Blender (atmos/, in the repo) load from <data>/jkgm/atmos.
    [ -d "$ROOT/hd/jkgm" ] && [ ! -e "$ROOT/hd/jkgm/atmos" ] && ln -s "$ROOT/atmos" "$ROOT/hd/jkgm/atmos"
    # HD cutscenes (hd/video/<name>.mov|mp4|m4v, same length as the original) load from <data>/hdvideo.
    mkdir -p "$ROOT/hd/video"
    [ ! -e "$ROOT/gamedata/jk1/hdvideo" ] && ln -s "$ROOT/hd/video" "$ROOT/gamedata/jk1/hdvideo"
fi

"$BIN" "$@" 2>&1 | tee "$ROOT/logs/last_run.log"
