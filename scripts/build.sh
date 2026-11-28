#!/bin/sh
# Build OpenJKDF2 natively for this Mac (Apple Silicon, arm64).
# Output: OpenJKDF2.app at the repo root. Build files live in build_darwin64/.
#
# Usage: scripts/build.sh          incremental build
#        scripts/build.sh clean    wipe build_darwin64 first
#        scripts/build.sh metal    the Metal renderer instead: OpenJKDF2-Metal.app, from build_metal/
#                                  (docs/metal-stage3-design.md; OpenGL stays the one you play)
set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [ "$1" = "clean" ]; then
    rm -rf build_darwin64 OpenJKDF2.app
fi

# Python build helpers (generate-iconset for the app icon) live in a private
# venv inside the repo so the system/conda Python is never touched.
VENV="$ROOT/build_openjkdf2_venv"
if [ ! -x "$VENV/bin/generate-iconset" ]; then
    echo "Setting up build helper venv..."
    python3 -m venv "$VENV"
    "$VENV/bin/python3" -m pip install --quiet --disable-pip-version-check cogapp generate-iconset
fi
export PATH="$VENV/bin:$PATH"

export OPENJKDF2_RELEASE_COMMIT="$(git log -1 --format=%H)"
export OPENJKDF2_RELEASE_COMMIT_SHORT="$(git rev-parse --short=8 HEAD)"
export OPENJKDF2_NO_ASAN=1

BUILD_DIR=build_darwin64
EXTRA=""
if [ "$1" = "metal" ]; then
    BUILD_DIR=build_metal
    EXTRA="-DOPENJKDF2_METAL=ON"
fi
mkdir -p "$BUILD_DIR"
cd "$BUILD_DIR"
cmake -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_BUILD_TYPE=Release $EXTRA ..
make -j"$(sysctl -n hw.ncpu)"

echo "Build done."
