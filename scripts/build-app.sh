#!/bin/bash
# Fabrique « Plume.app » (non signée par Apple ; signature fixe de Plume si fournie, sinon « ad hoc »).
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/Plume"
APP="build/Plume.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/AppIcon.iconset
cp "$BIN" "$APP/Contents/MacOS/Plume"
sed "s/BUILD_NUMBER/${GITHUB_RUN_NUMBER:-1}/" scripts/Info.plist > "$APP/Contents/Info.plist"
swift scripts/make-icon.swift build/icon.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon.png --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon.png --out "build/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
# Signature fixe si un certificat est fourni (SIGN_IDENTITY), sinon signature locale « ad hoc ».
# Une signature fixe garde la même identité d'une version à l'autre : le trousseau et les autorisations
# de macOS (micro, enregistrement de l'écran) reconnaissent l'app, sans redemander le mot de passe.
if [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --force --deep --timestamp=none ${SIGN_KEYCHAIN:+--keychain "$SIGN_KEYCHAIN"} --sign "$SIGN_IDENTITY" "$APP"
  echo "Signature fixe : $SIGN_IDENTITY"
else
  codesign --force --deep --sign - "$APP"
  echo "Signature locale (ad hoc)"
fi
codesign --verify --verbose "$APP"
codesign -d -r- "$APP" 2>&1 | grep designated || true
(cd build && ditto -c -k --sequesterRsrc --keepParent "Plume.app" "Plume.zip")
echo "OK : build/Plume.zip"
