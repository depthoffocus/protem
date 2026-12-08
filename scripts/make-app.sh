#!/bin/sh
# Builds a binary (debug for dev, release for prod) and wraps it in a
# minimal .app bundle, then zips the bundle for distribution.
# Usage: ./make-app.sh [dev|prod] [--universal]
#
#   dev         -> release/Protem-dev.app (io.github.depthoffocus.protem.dev)
#   prod        -> release/Protem.app     (io.github.depthoffocus.protem) [default]
#   --universal Build a universal (arm64 + x86_64) binary
#
# The bundle is also archived as:
#   release/protem[-dev]-<version>[-universal].zip
set -eu
# we are in a scripts/ subdirectory
cd "$(dirname "$0")/../"

MODE=""
UNIVERSAL=0
for arg in "$@"; do
    case "$arg" in
        dev|prod) MODE="$arg" ;;
        --universal) UNIVERSAL=1 ;;
        *)
            echo "Unknown argument: $arg (usage: ./make-app.sh [dev|prod] [--universal])" >&2
            exit 1
            ;;
    esac
done
MODE="${MODE:-prod}"
RELEASE_DIR="release"

case "$MODE" in
    dev)
        BUNDLE_ID="io.github.depthoffocus.protem.dev"
        APP="Protem-dev.app"
        BUNDLE_NAME="Protem (dev)"
        CONFIG=debug
        ;;
    prod)
        BUNDLE_ID="io.github.depthoffocus.protem"
        APP="Protem.app"
        BUNDLE_NAME="Protem"
        CONFIG=release
        ;;
    *)
        echo "Unknown mode: $MODE (use 'dev' or 'prod')" >&2
        exit 1
        ;;
esac

# The app's version and copyright live in AppInfo; extract them so the
# bundle's Info.plist matches what the app displays.
VERSION="$(sed -n 's/.*static let version = "\([^"]*\)".*/\1/p' Sources/Protem/AppInfo.swift)"
COPYRIGHT="$(sed -n 's/.*static let copyright = "\([^"]*\)".*/\1/p' Sources/Protem/AppInfo.swift)"
if [ -z "$VERSION" ] || [ -z "$COPYRIGHT" ]; then
    echo "Could not extract version/copyright from Sources/Protem/AppInfo.swift" >&2
    exit 1
fi

rm -rf "$RELEASE_DIR/$APP"
mkdir -p "$RELEASE_DIR/$APP/Contents/MacOS"

if [ "$UNIVERSAL" -eq 1 ]; then
    # Build each slice into its own scratch directory, then combine with lipo.
    swift build -c "$CONFIG" --triple arm64-apple-macosx --scratch-path .build/universal-arm64
    swift build -c "$CONFIG" --triple x86_64-apple-macosx --scratch-path .build/universal-x86_64
    lipo -create \
        -output "$RELEASE_DIR/$APP/Contents/MacOS/Protem" \
        ".build/universal-arm64/$CONFIG/Protem" \
        ".build/universal-x86_64/$CONFIG/Protem"
else
    swift build -c "$CONFIG"
    cp .build/$CONFIG/Protem "$RELEASE_DIR/$APP/Contents/MacOS/Protem"
fi

# --- App icon -----------------------------------------------------------
# The icon is generated from Resources/AppIcon.png (a 1024x1024 PNG) at
# build time, so that single PNG is the only icon source to manage. The
# .icns is written straight into the bundle and referenced via
# CFBundleIconFile. If the PNG is absent, the build proceeds without an
# icon (ICON_PLIST stays empty and the key is omitted from the plist).
ICON_PLIST=""
ICON_SRC="Resources/AppIcon.png"
if [ -f "$ICON_SRC" ]; then
    ICON_TMP="$(mktemp -d)"
    ICONSET="$ICON_TMP/AppIcon.iconset"
    mkdir -p "$ICONSET"
    for spec in "16 icon_16x16" "32 icon_16x16@2x" "32 icon_32x32" "64 icon_32x32@2x" \
                "128 icon_128x128" "256 icon_128x128@2x" "256 icon_256x256" \
                "512 icon_256x256@2x" "512 icon_512x512" "1024 icon_512x512@2x"; do
        sips -z "${spec%% *}" "${spec%% *}" "$ICON_SRC" \
             --out "$ICONSET/${spec##* }.png" >/dev/null
    done
    mkdir -p "$RELEASE_DIR/$APP/Contents/Resources"
    iconutil -c icns "$ICONSET" -o "$RELEASE_DIR/$APP/Contents/Resources/AppIcon.icns"
    rm -rf "$ICON_TMP"
    ICON_PLIST="    <key>CFBundleIconFile</key>
    <string>AppIcon</string>"
fi

cat > "$RELEASE_DIR/$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>Protem</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleName</key>
    <string>$BUNDLE_NAME</string>
$ICON_PLIST
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>NSHumanReadableCopyright</key>
    <string>$COPYRIGHT</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF
# --- Zip archive --------------------------------------------------------
# Name the archive after the build parameters: protem (or protem-dev) for the
# mode, the version from AppInfo, and a -universal suffix when applicable.
if [ "$MODE" = "dev" ]; then
    ZIP_BASE="protem-dev"
else
    ZIP_BASE="protem"
fi
ZIP_NAME="$ZIP_BASE-$VERSION"
if [ "$UNIVERSAL" -eq 1 ]; then
    ZIP_NAME="$ZIP_NAME-universal"
fi
ZIP_FILE="$RELEASE_DIR/$ZIP_NAME.zip"
rm -f "$ZIP_FILE"
# Zip from inside release/ so the archive's top level is the .app bundle.
(cd "$RELEASE_DIR" && zip -r -X -q "$ZIP_NAME.zip" "$APP")

echo "Built $RELEASE_DIR/$APP — open it with: open $RELEASE_DIR/$APP"
echo "Zipped $ZIP_FILE"
