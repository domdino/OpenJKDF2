#!/bin/sh
# Bundle the whole remaster (engine, game data, HD textures, lighting, cutscenes) into one
# app on the Mac's own drive, for playing without the external drive (e.g. on a plane):
#
#   scripts/make_portable.sh [destination folder, default ~/Applications]
#   GAME=mots scripts/make_portable.sh       Mysteries of the Sith instead
#
# Makes "Jedi Knight Remaster Travel.app" (about 7 GB) or "Mysteries of the Sith Remaster
# Travel.app" (about 6 GB; Jedi Knight's level light maps are left out, MotS never loads them).
# Run it again after changes: only changed files are copied. No other games, no source assets
# or tools, no Windows-only GOG files.
#
# Saves and settings live in ~/Library/Application Support/<app name>, so rebuilding the app
# never touches them. The first launch starts from a copy of the current profile, settings and
# controls in the game's data folder. Log: ~/Library/Logs/<JediKnight|MotS>RemasterTravel.log
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${1:-$HOME/Applications}"
if [ "${GAME:-}" = "mots" ]; then
    NAME="Mysteries of the Sith Remaster Travel"; BUNDLE="com.dom.mots.travel"; LOGNAME="MotSRemasterTravel"
    DATA="$ROOT/gamedata/mots"; EXE="JKM.EXE"; ICON_APP="Mysteries of the Sith Remaster.app"
    # The engine picks its data folder before it reads -motsCompat, so both variables.
    ENVS='--env OPENJKMOTS_ROOT="$HOME_ROOT" --env OPENJKDF2_ROOT="$HOME_ROOT"'; ARGS=' --args -motsCompat'
    # Jedi Knight's level light maps (their names start with a digit) share hd/jkgm.
    EXTRA_EXCLUDE="--exclude=jkgm/lightmaps/[0-9]* --exclude=JKMStart.exe --exclude=OLHOOK.DLL --exclude=regs.cmd"
else
    NAME="Jedi Knight Remaster Travel"; BUNDLE="com.dom.jediknight.travel"; LOGNAME="JediKnightRemasterTravel"
    DATA="$ROOT/gamedata/jk1"; EXE="JK.EXE"; ICON_APP="Jedi Knight Remaster.app"
    ENVS='--env OPENJKDF2_ROOT="$HOME_ROOT"'; ARGS=''
    EXTRA_EXCLUDE=""
fi
APP="$DEST/$NAME.app"
RES="$APP/Contents/Resources"

# The Metal build if it's there (scripts/build.sh metal), else the OpenGL one.
ENGINE="OpenJKDF2-Metal.app"
[ -x "$ROOT/$ENGINE/Contents/MacOS/openjkdf2-64" ] || ENGINE="OpenJKDF2.app"
[ -x "$ROOT/$ENGINE/Contents/MacOS/openjkdf2-64" ] || { echo "No build, run scripts/build.sh first."; exit 1; }
[ -f "$DATA/$EXE" ] || { echo "No game data in $DATA."; exit 1; }
mkdir -p "$APP/Contents/MacOS" "$RES/engine" "$RES/data" "$RES/seed"

# Engine.
for other in OpenJKDF2.app OpenJKDF2-Metal.app; do [ "$other" = "$ENGINE" ] || rm -rf "$RES/engine/$other"; done
rsync -a --delete "$ROOT/$ENGINE" "$RES/engine/"

# Game data, following the links run.sh makes (jkgm -> hd/jkgm with its atmos link,
# grade, hdvideo -> hd/video), so the copies are real files. The writable files (profile,
# settings, controls) go to seed/ instead.
set -f   # EXTRA_EXCLUDE is split into words but its patterns are for rsync, not the shell
# shellcheck disable=SC2086
rsync -aL --delete --delete-excluded \
    --exclude player --exclude openjkdf2_cvars.json --exclude openjkdf2_binds.json --exclude registry.json \
    --exclude '__support' --exclude 'GOGLauncher.exe' --exclude 'JKStart.exe' --exclude '*.dll' \
    --exclude 'goggame-*' --exclude 'webcache.zip' --exclude 'directplay.cmd' --exclude 'game.sdb' \
    --exclude '.DS_Store' $EXTRA_EXCLUDE \
    "$DATA/" "$RES/data/"
set +f
for f in player openjkdf2_cvars.json openjkdf2_binds.json registry.json; do
    [ -e "$DATA/$f" ] && rsync -a --delete "$DATA/$f" "$RES/seed/"
done

# Icon: the same one as the Desktop launcher.
TMP="$(mktemp -d)"
sh "$ROOT/scripts/make_launcher.sh" "$TMP" >/dev/null
cp "$TMP/$ICON_APP/Contents/Resources/JediKnight.icns" "$RES/"
rm -rf "$TMP"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key><string>$NAME</string>
	<key>CFBundleDisplayName</key><string>$NAME</string>
	<key>CFBundleIdentifier</key><string>$BUNDLE</string>
	<key>CFBundleExecutable</key><string>launcher</string>
	<key>CFBundleIconFile</key><string>JediKnight</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleVersion</key><string>1.0</string>
	<key>LSMinimumSystemVersion</key><string>11.0</string>
</dict>
</plist>
EOF

# The launcher builds a writable game folder in Application Support: links to the read-only
# data inside the app (refreshed every launch, so a rebuilt app is picked up), plus the
# profile and settings, copied from seed/ the first time only. Then macOS opens the engine
# (its own app, so it finds its shaders) on that folder.
cat > "$APP/Contents/MacOS/launcher" <<EOF
#!/bin/sh
# $NAME launcher (scripts/make_portable.sh).
RES="\$(cd "\$(dirname "\$0")/../Resources" && pwd)"
HOME_ROOT="\$HOME/Library/Application Support/$NAME"
mkdir -p "\$HOME_ROOT"
for item in "\$RES/data"/*; do
    ln -sfn "\$item" "\$HOME_ROOT/\$(basename "\$item")"
done
for name in player openjkdf2_cvars.json openjkdf2_binds.json registry.json; do
    [ -e "\$HOME_ROOT/\$name" ] || { [ -e "\$RES/seed/\$name" ] && cp -R "\$RES/seed/\$name" "\$HOME_ROOT/\$name"; }
done
LOG="\$HOME/Library/Logs/$LOGNAME.log"
ENGINE="\$(ls -d "\$RES/engine/"*.app | head -1)"   # the one engine app copied in (Metal or OpenGL)
exec /usr/bin/open -n -a "\$ENGINE" $ENVS --stdout "\$LOG" --stderr "\$LOG"$ARGS
EOF
chmod +x "$APP/Contents/MacOS/launcher"
touch "$APP"
echo "made $APP ($(du -sh "$APP" | cut -f1))"
