#!/bin/sh
# Scripted before/after capture: loads a level, freezes the AI, waits for it to
# settle, times frames, saves a PNG and quits. Fully silent: no visible window,
# no Dock icon, no focus stealing (renders offscreen) and no sound.
#
# Usage: scripts/capture.sh NAME [setting=value ...]
#   NAME            output name, e.g. bloom-on (keep it short)
#   setting=value   engine cvars, e.g. r_enableBloom=1 r_enableSSAO=1
#                   r_ssaaMultiple=2 r_enableTextureFilter=1 r_fov=74,
#                   r_enableGrade=1 r_gradeLut=grade/identity.cube r_gradeStrength=0.5,
#                   plus hidpi=0/1 and fullscreen=0/1
#
# Baseline for every run: HiDPI on, windowed, vsync off, no fps cap, all effects
# off. Vsync is off so frame times show real cost, not the display refresh.
#
# Env: CAPTURE_MAP (default 01narshadda.jkl), CAPTURE_DELAY (s, default 8),
#      CAPTURE_FRAMES (default 600), CAPTURE_HD (1 = use hd/jkgm textures, 0 = originals, bake = original textures with the baked light), CAPTURE_WARP ("x y z pitch yaw roll", camera
#      position; each run prints the warp it ended at, so a good view can be reused),
#      CAPTURE_PITCH (head pitch in degrees, + = look up),
#      CAPTURE_VIDEO (e.g. 'video\\01-02a.smk': shoot that cutscene CAPTURE_DELAY s in),
#      CAPTURE_HDVIDEO (folder of HD cutscene replacements, default hd/video),
#      CAPTURE_CAMERA (1 = third-person camera, to see Kyle),
#      CAPTURE_BIN=metal (run the Metal renderer build, OpenJKDF2-Metal.app),
#      CAPTURE_SAVE=/path/to/file.jks (restore that save once the level is up; e.g. Dom's autosave),
#      CAPTURE_TURN=deg/s (turn the player steadily while timing: motion checks),
#      CAPTURE_AIMZOOM=1 (as if the gamepad's left trigger is held: the aim zoom),
#      CAPTURE_MENU=1 (no level: shoot the main menu CAPTURE_DELAY s after launch; try 25),
#      CAPTURE_CAMOFF ("x y z", with CAPTURE_CAMERA=1: camera there in Kyle's frame looking at him,
#      x right, y forward, z up, e.g. "0.25 0.3 0.05" to see the gun in his hand),
#      CAPTURE_KEY (e.g. kyrun0.key: play that animation on the player as timing starts),
#      CAPTURE_CMDS (cheats/console commands, ';'-separated, e.g. red5), CAPTURE_WEAPON (10 = saber),
#      CAPTURE_SEQ=1 (save every timed frame and make NAME.mp4; use r_fpslimit=60 for real-time speed),
#      CAPTURE_SIZE=WxH (window size in points, e.g. 1728x1117 = MacBook Retina; still off-screen)
#      CAPTURE_GAME=mots (Mysteries of the Sith instead of Jedi Knight; CAPTURE_MAP defaults to s1l1_rebelbase.jkl),
#      CAPTURE_SKIPCUT=1 (skip cutscenes as Escape would; on by default for MotS, whose levels open with one),
#      CAPTURE_ORIGINAL=1 (the 1997 game, for the left side of side-by-sides: original models, original
#      textures, remaster 0, no filtering, whatever settings are passed)
# Output: logs/captures/NAME.png and NAME.log; the stats line is printed.
set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAME="$1"
if [ -z "$NAME" ]; then
    sed -n 2,18p "$0"
    exit 1
fi
shift

BIN="$ROOT/OpenJKDF2.app/Contents/MacOS/openjkdf2-64"
# CAPTURE_BIN=metal: the Metal renderer build (scripts/build.sh metal) instead.
[ "${CAPTURE_BIN:-}" = "metal" ] && BIN="$ROOT/OpenJKDF2-Metal.app/Contents/MacOS/openjkdf2-64"
GAME="$ROOT/gamedata/jk1"
CAPROOT="$ROOT/gamedata/capture"
# CAPTURE_GAME=mots: Mysteries of the Sith (data in gamedata/mots, its own capture profile).
MOTS=0
EXE=JK.EXE
if [ "${CAPTURE_GAME:-}" = "mots" ]; then
    MOTS=1
    EXE=JKM.EXE
    GAME="$ROOT/gamedata/mots"
    CAPROOT="$ROOT/gamedata/capture_mots"
fi
OUT_DIR="$ROOT/logs/captures"
mkdir -p "$OUT_DIR" "$CAPROOT/player"

# Captures run from their own data root so they never touch your real player
# profiles, saves or settings: links to the game data, plus its own player folder.
for item in $EXE Episode Resource MUSIC; do
    [ -e "$CAPROOT/$item" ] || ln -s "$GAME/$item" "$CAPROOT/$item"
done
[ -e "$CAPROOT/grade" ] || ln -s "$ROOT/grade" "$CAPROOT/grade"
# HD cutscenes: CAPTURE_HDVIDEO picks the folder (default hd/video).
rm -f "$CAPROOT/hdvideo"
HDVIDEO="${CAPTURE_HDVIDEO:-$ROOT/hd/video}"
[ -d "$HDVIDEO" ] && ln -s "$HDVIDEO" "$CAPROOT/hdvideo"
# HD textures: on unless CAPTURE_HD=0 (for before/after comparisons).
rm -f "$CAPROOT/jkgm"
ORIG="${CAPTURE_ORIGINAL:-0}"
# Fog volumes placed in Blender (atmos/, in the repo) load from jkgm/atmos.
[ -d "$ROOT/hd/jkgm" ] && [ ! -e "$ROOT/hd/jkgm/atmos" ] && ln -s "$ROOT/atmos" "$ROOT/hd/jkgm/atmos"
if [ "${CAPTURE_HD:-1}" = "1" ] && [ "$ORIG" != "1" ] && [ -d "$ROOT/hd/jkgm" ]; then
    ln -s "$ROOT/hd/jkgm" "$CAPROOT/jkgm"
elif [ "${CAPTURE_HD:-1}" = "bake" ] && [ "$ORIG" != "1" ] && [ -d "$ROOT/hd/jkgm" ]; then
    # Baked lighting and fog, original textures: tells a texture problem from a lighting one.
    BAKEONLY="$ROOT/logs/captures/.jkgm_bake"
    rm -rf "$BAKEONLY"; mkdir -p "$BAKEONLY"
    ln -s "$ROOT/hd/jkgm/lightmaps" "$BAKEONLY/lightmaps"
    ln -s "$ROOT/atmos" "$BAKEONLY/atmos"
    ln -s "$BAKEONLY" "$CAPROOT/jkgm"
fi
# The 1997 game: set the converted models (loose files in 3do) aside for this run only.
ORIG_CVARS=""
if [ "$ORIG" = "1" ]; then
    ORIG_CVARS="remaster=0 r_enableTextureFilter=0"
    if [ -d "$CAPROOT/3do" ]; then
        mv "$CAPROOT/3do" "$CAPROOT/3do.remaster"
        trap 'mv "$CAPROOT/3do.remaster" "$CAPROOT/3do"' EXIT INT TERM
    fi
fi

# Default camera for level 1: the spawn room, facing the green sign (same room as
# the north star frame). Other maps start wherever the level puts the player.
WARP="${CAPTURE_WARP:-}"
if [ -z "$WARP" ] && [ "$MOTS" = "0" ] && [ "${CAPTURE_MAP:-01narshadda.jkl}" = "01narshadda.jkl" ]; then
    WARP="-10.4434 -5.4551 -1.1299 0 -59.98 0"
fi

# CAPTURE_SAVE: copy the save into every capture profile folder so the engine finds it.
# CAPTURE_SAVE=@roundtrip saves the game as the capture starts and restores it 3 s later.
SAVE_ARG=""
if [ "${CAPTURE_SAVE:-}" = "@roundtrip" ]; then SAVE_ARG="@roundtrip"
elif [ -n "${CAPTURE_SAVE:-}" ]; then for d in "$CAPROOT"/player/*/; do cp "$CAPTURE_SAVE" "$d"; done; SAVE_ARG="$(basename "$CAPTURE_SAVE")"; fi
# CAPTURE_MENU=1 launches to the menus instead of straight into a level.
LAUNCH_ARGS="-autostart -sp -episode JK1 -map ${CAPTURE_MAP:-01narshadda.jkl}"
[ "$MOTS" = "1" ] && LAUNCH_ARGS="-motsCompat -autostart -sp -episode JKM -map ${CAPTURE_MAP:-s1l1_rebelbase.jkl}"
[ "${CAPTURE_MENU:-}" = "1" ] && LAUNCH_ARGS=""
BASELINE="hidpi=1 fullscreen=0 r_enableVsync=0 r_fpslimit=0 r_enableBloom=0 r_enableSSAO=0 r_ssaaMultiple=1 r_enableTextureFilter=0 r_enableGrade=0 r_perPixelLighting=0 r_glowLights=0 r_reflections=0 r_wetness=0.6 r_specular=1 r_reflectionStrength=1 r_haze=0 r_hazeDensity=0.08 r_hazeStrength=1 r_lightShafts=0 r_shaftStrength=1 r_anisotropy=8 r_reflectionRoughness=0.5"

# Muted: OpenAL Soft (sound effects) and SDL audio (music, cutscenes) both get
# silent drivers. SDL_MAC_BACKGROUND_APP keeps it out of the Dock and from taking
# focus; the engine hides its window in capture mode. "script" gives the engine a
# tty so its log isn't buffered.
ALSOFT_DRIVERS=null \
SDL_AUDIO_DRIVER=dummy \
SDL_MAC_BACKGROUND_APP=1 \
OPENJKDF2_ROOT="$CAPROOT" \
OPENJKMOTS_ROOT="$CAPROOT" \
OPENJKDF2_CAPTURE="$OUT_DIR/$NAME.png" \
OPENJKDF2_CAPTURE_CVARS="$BASELINE $* $ORIG_CVARS" \
OPENJKDF2_CAPTURE_WARP="$WARP" \
OPENJKDF2_CAPTURE_PITCH="${CAPTURE_PITCH:-}" \
OPENJKDF2_CAPTURE_DELAY="${CAPTURE_DELAY:-8}" \
OPENJKDF2_CAPTURE_FRAMES="${CAPTURE_FRAMES:-600}" \
OPENJKDF2_CAPTURE_VIDEO="${CAPTURE_VIDEO:-}" \
OPENJKDF2_CAPTURE_CAMERA="${CAPTURE_CAMERA:-0}" \
OPENJKDF2_CAPTURE_CAMOFF="${CAPTURE_CAMOFF:-}" \
OPENJKDF2_METAL_TESTCLEAR="${CAPTURE_METAL_TESTCLEAR:-}" \
OPENJKDF2_CAPTURE_KEY="${CAPTURE_KEY:-}" \
OPENJKDF2_CAPTURE_CMDS="${CAPTURE_CMDS:-}" \
OPENJKDF2_CAPTURE_WEAPON="${CAPTURE_WEAPON:-}" \
OPENJKDF2_CAPTURE_SEQ="${CAPTURE_SEQ:-}" \
OPENJKDF2_CAPTURE_SIZE="${CAPTURE_SIZE:-}" \
OPENJKDF2_CAPTURE_MENU="${CAPTURE_MENU:-}" \
OPENJKDF2_CAPTURE_SKIPCUT="${CAPTURE_SKIPCUT:-$MOTS}" \
OPENJKDF2_CAPTURE_AIMZOOM="${CAPTURE_AIMZOOM:-}" \
OPENJKDF2_CAPTURE_TURN="${CAPTURE_TURN:-}" \
OPENJKDF2_CAPTURE_SAVE="$SAVE_ARG" \
    script -q /dev/null "$BIN" $LAUNCH_ARGS \
    < /dev/null > "$OUT_DIR/$NAME.log" 2>&1 || true

if [ "${CAPTURE_SEQ:-}" = "1" ] && ls "$OUT_DIR/${NAME}_0000.png" >/dev/null 2>&1; then
    sleep 2
    ffmpeg -nostdin -v error -y -framerate 60 -i "$OUT_DIR/${NAME}_%04d.png" -c:v libx264 -pix_fmt yuv420p -crf 16 "$OUT_DIR/$NAME.mp4" \
        && rm -f "$OUT_DIR/${NAME}"_[0-9][0-9][0-9][0-9].png && echo "clip: $OUT_DIR/$NAME.mp4"
fi
tr -d '\r' < "$OUT_DIR/$NAME.log" | grep "ignored)" || true
if ! tr -d '\r' < "$OUT_DIR/$NAME.log" | grep "^CAPTURE: frames"; then
    echo "Capture failed, see $OUT_DIR/$NAME.log"
    exit 1
fi
