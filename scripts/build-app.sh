#!/bin/bash
# Fabrique « Cours en sourdine.app » (non signée par Apple : signature locale « ad hoc »).
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/CoursEnSourdine"
APP="build/Cours en sourdine.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/AppIcon.iconset
cp "$BIN" "$APP/Contents/MacOS/CoursEnSourdine"
sed "s/BUILD_NUMBER/${GITHUB_RUN_NUMBER:-1}/" scripts/Info.plist > "$APP/Contents/Info.plist"
swift scripts/make-icon.swift build/icon.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon.png --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon.png --out "build/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - "$APP"
codesign --verify --verbose "$APP"
(cd build && ditto -c -k --sequesterRsrc --keepParent "Cours en sourdine.app" "Cours-en-sourdine.zip")
echo "OK : build/Cours-en-sourdine.zip"
