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
cat > "$OUT/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Space-Clean</string>
    <key>CFBundleDisplayName</key><string>Space-Clean</string>
    <key>CFBundleIdentifier</key><string>com.engpaulopeixoto.spaceclean</string>
    <key>CFBundleExecutable</key><string>SpaceClean</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
# Ad-hoc signature so macOS runs the local build.
codesign --force --sign - "$OUT" > /dev/null
echo "Pronto: $OUT"
