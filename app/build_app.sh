#!/bin/bash
# Builds "Space Clean.app" from this Swift package.
# usage: app/build_app.sh                  -> app/build/Space Clean.app
#        app/build_app.sh --install        -> also copies it to /Applications
#        app/build_app.sh --dmg            -> also makes app/build/Space Clean <version>.dmg
#        app/build_app.sh --install --dmg  -> both
#
# Distribution outside this Mac (optional):
#   SPACECLEAN_DEVELOPER_ID="Developer ID Application: Name (TEAMID)" signs with
#   the hardened runtime and a secure timestamp, as Gatekeeper requires;
#   SPACECLEAN_NOTARY_PROFILE=<profile> (made once with
#   `xcrun notarytool store-credentials <profile>`) also notarizes the .dmg and
#   staples the ticket, so it opens without warnings on any Mac.
set -euo pipefail

INSTALL=0
MAKE_DMG=0
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=1 ;;
        --dmg) MAKE_DMG=1 ;;
        *)
            echo "Opção desconhecida: $arg (use --install e/ou --dmg)" >&2
            exit 2
            ;;
    esac
done

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$APP_DIR/.." && pwd)"
OUT="$APP_DIR/build/Space Clean.app"
VERSION="1.0.1"
BUILD_NUMBER="101"

# The app checks the runner and its installer against hashes compiled into it
# (Engine/PrivFiles.swift) before running them as root. Write those hashes
# from the files being bundled, so the two always match.
"$REPO_ROOT/scripts/priv_file_sha.sh" > /dev/null

cd "$APP_DIR"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/SpaceClean"

# Assemble and sign in a scratch folder outside the project. A project kept in
# an iCloud Drive folder (Documents, Desktop) gets Finder information attached
# to every new file, even right after `xattr -c`, and codesign refuses a bundle
# that carries it ("resource fork, Finder information, or similar detritus").
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/spaceclean-app.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT # SAFE: scratch folder this script created
APP="$STAGE/Space Clean.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SpaceClean"

# The one-time administrator authorization: the runner, its installer and the
# sudo shim the app puts first on the CLI's PATH (Engine/PrivilegedRunner.swift).
cp "$REPO_ROOT/lib/priv/spaceclean-priv" "$REPO_ROOT/lib/priv/install-priv.sh" "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/priv-shim"
cp "$REPO_ROOT/lib/priv/shim/sudo" "$APP/Contents/Resources/priv-shim/sudo"
chmod 755 "$APP/Contents/Resources/spaceclean-priv" "$APP/Contents/Resources/install-priv.sh" "$APP/Contents/Resources/priv-shim/sudo"

# App icon: render the logo once at 1024 px, then let macOS make every size.
ICONSET="$STAGE/AppIcon.iconset"
mkdir -p "$ICONSET"
"$BIN" --export-icon "$ICONSET/icon_512x512@2x.png"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${size}x${size}.png" > /dev/null
    double=$((size * 2))
    if [[ $size -lt 512 ]]; then
        sips -z "$double" "$double" "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${size}x${size}@2x.png" > /dev/null
    fi
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Liquid Glass icon (macOS 26 and later): design/AppIcon.icon holds the Icon
# Composer settings; its layers come from the drawing code, like the icon
# above. actool (Xcode 26 or later) compiles it into Assets.car, which macOS
# 26 shows with glass, dark, clear and tinted looks, plus an AppIcon.icns for
# earlier macOS that replaces the one above. Without that actool, the .icns
# above stays.
ICON_SRC="$STAGE/AppIcon.icon"
mkdir -p "$ICON_SRC/Assets" "$STAGE/icon-out"
cp "$APP_DIR/design/AppIcon.icon/icon.json" "$ICON_SRC/"
"$BIN" --export-icon-layers "$ICON_SRC/Assets"
HAS_GLASS_ICON=0
if xcrun actool "$ICON_SRC" --compile "$STAGE/icon-out" --platform macosx \
    --minimum-deployment-target 14.0 --app-icon AppIcon --include-all-app-icons \
    --output-partial-info-plist "$STAGE/icon-out/partial.plist" > /dev/null 2>&1 &&
    [[ -f "$STAGE/icon-out/Assets.car" ]]; then
    cp "$STAGE/icon-out/Assets.car" "$APP/Contents/Resources/"
    [[ -f "$STAGE/icon-out/AppIcon.icns" ]] && cp "$STAGE/icon-out/AppIcon.icns" "$APP/Contents/Resources/"
    HAS_GLASS_ICON=1
else
    echo "Aviso: actool sem suporte a .icon (precisa do Xcode 26+); usando só o ícone clássico." >&2
fi
cat > "$APP/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Space Clean</string>
    <key>CFBundleDisplayName</key><string>Space Clean</string>
    <key>CFBundleIdentifier</key><string>com.engpaulopeixoto.spaceclean</string>
    <key>CFBundleExecutable</key><string>SpaceClean</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>VERSION</string>
    <key>CFBundleVersion</key><string>BUILD_NUMBER</string>
    <key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSAppleEventsUsageDescription</key><string>O Space Clean usa os Eventos do Sistema para listar e remover itens de início de sessão de apps desinstalados.</string>
</dict>
</plist>
PLIST
sed -i '' -e "s/<string>VERSION<\/string>/<string>$VERSION<\/string>/" \
    -e "s/<string>BUILD_NUMBER<\/string>/<string>$BUILD_NUMBER<\/string>/" "$APP/Contents/Info.plist"
if [[ $HAS_GLASS_ICON == 1 ]]; then
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string AppIcon" "$APP/Contents/Info.plist"
fi
# Sign with the "Space-Clean Dev" certificate when this Mac has one
# (app/make_signing_cert.sh creates it): the same signature on every build lets
# macOS keep Full Disk Access and folder permissions. Without it, an ad-hoc
# signature still runs, but macOS treats each build as a new app.
SIGN_ARGS=()
if [[ -n "${SPACECLEAN_DEVELOPER_ID:-}" ]]; then
    SIGN_ID="$SPACECLEAN_DEVELOPER_ID"
    SIGN_ARGS=(--options runtime --timestamp)
else
    SIGN_ID="${SPACECLEAN_SIGN_IDENTITY:-Space-Clean Dev}"
    if ! security find-certificate -c "$SIGN_ID" > /dev/null 2>&1; then
        echo "Aviso: certificado \"$SIGN_ID\" não encontrado; assinando sem identidade (rode app/make_signing_cert.sh)." >&2
        SIGN_ID="-"
    fi
fi
if [[ -n "${SPACECLEAN_NOTARY_PROFILE:-}" && -z "${SPACECLEAN_DEVELOPER_ID:-}" ]]; then
    echo "SPACECLEAN_NOTARY_PROFILE precisa de SPACECLEAN_DEVELOPER_ID: a Apple só notariza apps assinados com Developer ID." >&2
    exit 2
fi
xattr -cr "$APP"
codesign --force "${SIGN_ARGS[@]+"${SIGN_ARGS[@]}"}" --sign "$SIGN_ID" "$APP" > /dev/null
codesign --verify --strict "$APP"

# ditto keeps the signed bundle intact; attributes iCloud adds to the copy
# later do not touch the signed contents.
rm -rf "$OUT" "$APP_DIR/build/Space-Clean.app" # SAFE: build output this script owns (and its old name)
mkdir -p "$(dirname "$OUT")"
ditto "$APP" "$OUT"
echo "Pronto: $OUT"

if [[ $INSTALL == 1 ]]; then
    DEST="/Applications/Space Clean.app"
    osascript -e 'quit app "Space Clean"' > /dev/null 2>&1 || true
    osascript -e 'quit app "Space-Clean"' > /dev/null 2>&1 || true
    rm -rf "$DEST" # SAFE: the copy of this app that --install put there
    # The app used to be called "Space-Clean"; drop that older copy.
    rm -rf "/Applications/Space-Clean.app" # SAFE: this app's own copy under its old name
    ditto "$APP" "$DEST"
    echo "Instalado: $DEST"
fi

if [[ $MAKE_DMG == 1 ]]; then
    # Disk image with the app and a link to /Applications, so it installs by
    # dragging one onto the other.
    DMG="$APP_DIR/build/Space Clean $VERSION.dmg"
    DMG_ROOT="$STAGE/dmg"
    mkdir -p "$DMG_ROOT"
    ditto "$APP" "$DMG_ROOT/Space Clean.app"
    ln -s /Applications "$DMG_ROOT/Applications"
    rm -f "$DMG" # SAFE: build output this script owns
    hdiutil create -quiet -volname "Space Clean $VERSION" -srcfolder "$DMG_ROOT" -fs HFS+ -format UDZO "$DMG"
    codesign --force "${SIGN_ARGS[@]+"${SIGN_ARGS[@]}"}" --sign "$SIGN_ID" "$DMG" > /dev/null
    hdiutil verify -quiet "$DMG"
    if [[ -n "${SPACECLEAN_NOTARY_PROFILE:-}" ]]; then
        echo "Enviando para a notarização da Apple (leva alguns minutos)..."
        xcrun notarytool submit "$DMG" --keychain-profile "$SPACECLEAN_NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG"
        spctl --assess --type open --context context:primary-signature "$DMG"
    fi
    echo "Imagem de disco: $DMG"
fi
