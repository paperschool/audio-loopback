#!/bin/bash
# Build a release LoopbackMic.app and install it to a stable location so the
# icon cache / cmd-Tab switcher stay put and you can launch it like a normal app.
#
#   ./build.sh              → installs to /Applications
#   ./build.sh .            → installs into the project folder
#   ./build.sh ~/Desktop    → installs wherever you point it
set -e
cd "$(dirname "$0")"
DEST="${1:-/Applications}"
CONFIG="${CONFIG:-Release}"
LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

./generate.sh
mkdir -p .build

echo "Building ($CONFIG)…"
if ! xcodebuild -project LoopbackMic.xcodeproj -scheme LoopbackMic \
        -configuration "$CONFIG" -destination 'platform=macOS' \
        -derivedDataPath .build build > .build/last-build.log 2>&1; then
    echo "Build failed — tail of log:"; tail -25 .build/last-build.log; exit 1
fi

APP=$(find .build/Build/Products -maxdepth 3 -name "LoopbackMic.app" | head -1)
[ -n "$APP" ] || { echo "Built app not found"; exit 1; }

TARGET="$DEST/LoopbackMic.app"
rm -rf "$TARGET"
if ! cp -R "$APP" "$TARGET" 2>/dev/null; then
    echo "Couldn't write to $DEST. Try a writable path, e.g.:  ./build.sh ."
    exit 1
fi

# Refresh LaunchServices + Dock so the icon shows immediately.
"$LSREG" -f "$TARGET" 2>/dev/null || true
touch "$TARGET"
killall Dock 2>/dev/null || true

echo "Installed: $TARGET"
echo "Launch:    open \"$TARGET\""
