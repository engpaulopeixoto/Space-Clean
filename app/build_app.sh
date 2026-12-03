#!/bin/bash
# Builds "Space-Clean.app" from this Swift package.
# usage: app/build_app.sh            -> app/build/Space-Clean.app
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="$APP_DIR/build/Space-Clean.app"

cd "$APP_DIR"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/SpaceClean"

rm -rf "$OUT" # SAFE: build output this script owns
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN" "$OUT/Contents/MacOS/SpaceClean"

# App icon: render the logo once at 1024 px, then let macOS make every size.
ICONSET="$APP_DIR/build/AppIcon.iconset"
rm -rf "$ICONSET" # SAFE: build output this script owns
mkdir -p "$ICONSET"
"$BIN" --export-icon "$ICONSET/icon_512x512@2x.png"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${size}x${size}.png" > /dev/null
    double=$((size * 2))
    if [[ $size -lt 512 ]]; then
        sips -z "$double" "$double" "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${size}x${size}@2x.png" > /dev/null
    fi
done
iconutil -c icns "$ICONSET" -o "$OUT/Contents/Resources/AppIcon.icns"
cat > "$OUT/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Space-Clean</string>
    <key>CFBundleDisplayName</key><string>Space-Clean</string>
    <key>CFBundleIdentifier</key><string>com.engpaulopeixoto.spaceclean</string>
    <key>CFBundleExecutable</key><string>SpaceClean</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
# Ad-hoc signature so macOS runs the local build. Extended attributes first:
# a folder synced by iCloud Drive (Documents, Desktop) tags every file, and
# codesign refuses a bundle that carries "resource fork, Finder information".
xattr -cr "$OUT"
codesign --force --sign - "$OUT" > /dev/null
echo "Pronto: $OUT"
