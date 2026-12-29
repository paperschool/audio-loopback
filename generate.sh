#!/bin/bash
# Regenerate the Xcode project. XcodeGen 2.46 emits objectVersion 77 (Xcode 16);
# Xcode 15.4 needs <=60, and this project uses no synchronized-folder features,
# so downgrading the format is safe.
set -e
cd "$(dirname "$0")"
xcodegen generate
sed -i '' 's/objectVersion = 77;/objectVersion = 60;/' LoopbackMic.xcodeproj/project.pbxproj
echo "Project generated (objectVersion patched to 60)."
