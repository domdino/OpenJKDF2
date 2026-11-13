#!/bin/sh
# Make a double-click launcher on the Desktop: "Jedi Knight Remaster.app", with the GOG icon,
# which starts the game the same way scripts/run.sh does (run.sh once first, to set up the
# links it makes in gamedata/jk1).
#
#   scripts/make_launcher.sh [destination folder, default ~/Desktop]
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${1:-$HOME/Desktop}"
APP="$DEST/Jedi Knight Remaster.app"
TMP="$(mktemp -d)"
ICO="$(ls "$ROOT"/gamedata/jk1/goggame-*.ico 2>/dev/null | head -1)"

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
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key><string>Jedi Knight Remaster</string>
	<key>CFBundleDisplayName</key><string>Jedi Knight Remaster</string>
	<key>CFBundleIdentifier</key><string>com.dom.jediknight.launcher</string>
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
# it asks macOS to open OpenJKDF2.app directly (which can read its own drive), with the same
# settings run.sh uses. The log goes to ~/Library/Logs/JediKnightRemaster.log.
cat > "$APP/Contents/MacOS/launcher" <<EOF
#!/bin/sh
# Jedi Knight Remaster launcher (scripts/make_launcher.sh).
ROOT="$ROOT"
if [ ! -d "\$ROOT/OpenJKDF2.app" ]; then
    /usr/bin/osascript -e 'display dialog "Can'"'"'t find the game at $ROOT. Is the drive connected?" buttons {"OK"} default button 1 with icon stop' >/dev/null
    exit 1
fi
LOG="\$HOME/Library/Logs/JediKnightRemaster.log"
exec /usr/bin/open -n -a "\$ROOT/OpenJKDF2.app" --env OPENJKDF2_ROOT="\$ROOT/gamedata/jk1" --stdout "\$LOG" --stderr "\$LOG"
EOF
chmod +x "$APP/Contents/MacOS/launcher"
codesign --force -s - "$APP" >/dev/null 2>&1 || true
touch "$APP"
rm -rf "$TMP"
echo "made $APP"
