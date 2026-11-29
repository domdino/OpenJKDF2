#!/bin/sh
# Make a double-click launcher on the Desktop: "Jedi Knight Remaster.app", with the GOG icon,
# which starts the game the same way scripts/run.sh does (run.sh once first, to set up the
# links it makes in gamedata/jk1).
#
#   scripts/make_launcher.sh [destination folder, default ~/Desktop]
#
# It opens the Metal build (OpenJKDF2-Metal.app, scripts/build.sh metal), falling back to the
# OpenGL one if that isn't built. RENDERER=gl makes a second launcher that always opens the
# OpenGL build, "Jedi Knight Remaster (OpenGL).app", in ~/Applications by default.
# GAME=mots makes "Mysteries of the Sith Remaster.app" instead (data in gamedata/mots, the
# MotS GOG icon, the engine started with -motsCompat; run.sh mots once first for its links).
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GAME="${GAME:-jk1}"
if [ "${RENDERER:-metal}" = "gl" ]; then
    DEST="${1:-$HOME/Applications}"
    APP="$DEST/Jedi Knight Remaster (OpenGL).app"
    NAME="Jedi Knight Remaster (OpenGL)"; BUNDLE_ID="com.dom.jediknight.launcher.gl"
    ENGINE="OpenJKDF2.app"; FALLBACK="OpenJKDF2.app"
else
    DEST="${1:-$HOME/Desktop}"
    APP="$DEST/Jedi Knight Remaster.app"
    NAME="Jedi Knight Remaster"; BUNDLE_ID="com.dom.jediknight.launcher"
    ENGINE="OpenJKDF2-Metal.app"; FALLBACK="OpenJKDF2.app"
fi
DATAENV="OPENJKDF2_ROOT"; ARGS=""; LOGNAME="JediKnightRemaster"; EXTRAENV=""
if [ "$GAME" = "mots" ]; then
    APP="$(echo "$APP" | sed 's/Jedi Knight Remaster/Mysteries of the Sith Remaster/')"
    NAME="$(echo "$NAME" | sed 's/Jedi Knight Remaster/Mysteries of the Sith Remaster/')"
    BUNDLE_ID="$(echo "$BUNDLE_ID" | sed 's/jediknight/mots/')"
    DATAENV="OPENJKMOTS_ROOT"; ARGS=" --args -motsCompat"; LOGNAME="MotSRemaster"
    # OPENJKDF2_ROOT too: the engine picks its data folder before it has read -motsCompat, so at
    # that point it reads the Jedi Knight variable (without it, it hangs probing a default folder).
    EXTRAENV=" --env OPENJKDF2_ROOT=\"\$ROOT/gamedata/mots\""
    # The links run.sh mots makes (grading, HD packs and light maps, HD cutscenes); the launcher
    # can't make them itself, since it can't write to the drive.
    [ -d "$ROOT/gamedata/mots" ] || { echo "No Mysteries of the Sith data in gamedata/mots"; exit 1; }
    [ -e "$ROOT/gamedata/mots/grade" ] || ln -s "$ROOT/grade" "$ROOT/gamedata/mots/grade"
    [ -d "$ROOT/hd/jkgm" ] && [ ! -e "$ROOT/gamedata/mots/jkgm" ] && ln -s "$ROOT/hd/jkgm" "$ROOT/gamedata/mots/jkgm"
    mkdir -p "$ROOT/hd/video_mots"
    [ -e "$ROOT/gamedata/mots/hdvideo" ] || ln -s "$ROOT/hd/video_mots" "$ROOT/gamedata/mots/hdvideo"
fi
mkdir -p "$DEST"
TMP="$(mktemp -d)"
ICO="$(ls "$ROOT"/gamedata/$GAME/goggame-*.ico 2>/dev/null | head -1)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if [ -n "$ICO" ]; then
    python3 - "$ICO" "$TMP/JediKnight.iconset" <<'EOF'
import os, sys
from PIL import Image
ico = Image.open(sys.argv[1])
ico.size = max(ico.info.get("sizes", [ico.size]))
im = ico.convert("RGBA")
os.makedirs(sys.argv[2], exist_ok=True)
for s in (16, 32, 128, 256, 512):
    im.resize((s, s), Image.LANCZOS).save("%s/icon_%dx%d.png" % (sys.argv[2], s, s))
    im.resize((s * 2, s * 2), Image.LANCZOS).save("%s/icon_%dx%d@2x.png" % (sys.argv[2], s, s))
EOF
    iconutil -c icns "$TMP/JediKnight.iconset" -o "$APP/Contents/Resources/JediKnight.icns"
fi
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key><string>$NAME</string>
	<key>CFBundleDisplayName</key><string>$NAME</string>
	<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
	<key>CFBundleExecutable</key><string>launcher</string>
	<key>CFBundleIconFile</key><string>JediKnight</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleVersion</key><string>1.0</string>
	<key>LSMinimumSystemVersion</key><string>11.0</string>
</dict>
</plist>
EOF
# The launcher can't read the drive itself: macOS blocks a new app from external volumes
# ("Operation not permitted") unless it's granted access. So it doesn't run scripts/run.sh;
# it asks macOS to open the engine app directly (which can read its own drive), with the same
# settings run.sh uses. The log goes to ~/Library/Logs/JediKnightRemaster.log.
cat > "$APP/Contents/MacOS/launcher" <<EOF
#!/bin/sh
# $NAME launcher (scripts/make_launcher.sh).
ROOT="$ROOT"
ENGINE="$ENGINE"
[ -d "\$ROOT/\$ENGINE" ] || ENGINE="$FALLBACK"
if [ ! -d "\$ROOT/\$ENGINE" ]; then
    /usr/bin/osascript -e 'display dialog "Can'"'"'t find the game at $ROOT. Is the drive connected?" buttons {"OK"} default button 1 with icon stop' >/dev/null
    exit 1
fi
LOG="\$HOME/Library/Logs/$LOGNAME.log"
exec /usr/bin/open -n -a "\$ROOT/\$ENGINE" --env $DATAENV="\$ROOT/gamedata/$GAME"$EXTRAENV --stdout "\$LOG" --stderr "\$LOG"$ARGS
EOF
chmod +x "$APP/Contents/MacOS/launcher"
codesign --force -s - "$APP" >/dev/null 2>&1 || true
touch "$APP"
rm -rf "$TMP"
echo "made $APP"
