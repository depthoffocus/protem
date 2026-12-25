#!/bin/sh
# Packages an already-built Protem.app (built by `make app` / `make app-dev`
# via xcodebuild) into release/ and zips it for distribution. All bundle
# contents — Info.plist, icon, framework — come from xcodebuild; this
# script only copies and archives.
# Usage: ./package-app.sh dev|prod <path-to-built-Protem.app>
#
#   dev  -> release/Protem-dev.app, zipped as release/protem-dev-<version>.zip
#   prod -> release/Protem.app,     zipped as release/protem-<version>.zip
#
# <version> is read from the built bundle's Info.plist
# (CFBundleShortVersionString, source of truth: MARKETING_VERSION in
# project.yml). The zip's top level is the .app bundle.
set -eu
# we are in a scripts/ subdirectory
cd "$(dirname "$0")/../"

if [ "$#" -ne 2 ]; then
    echo "Usage: ./package-app.sh dev|prod <path-to-built-Protem.app>" >&2
    exit 1
fi
MODE="$1"
SRC_APP="$2"

case "$MODE" in
    dev)
        APP="Protem-dev.app"
        ZIP_BASE="protem-dev"
        ;;
    prod)
        APP="Protem.app"
        ZIP_BASE="protem"
        ;;
    *)
        echo "Unknown mode: $MODE (use 'dev' or 'prod')" >&2
        exit 1
        ;;
esac

if [ ! -d "$SRC_APP" ]; then
    echo "Built app not found: $SRC_APP" >&2
    exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SRC_APP/Contents/Info.plist")"
if [ -z "$VERSION" ]; then
    echo "Could not read CFBundleShortVersionString from $SRC_APP/Contents/Info.plist" >&2
    exit 1
fi

RELEASE_DIR="release"
rm -rf "$RELEASE_DIR/$APP"
mkdir -p "$RELEASE_DIR"
ditto "$SRC_APP" "$RELEASE_DIR/$APP"

ZIP_NAME="$ZIP_BASE-$VERSION"
ZIP_FILE="$RELEASE_DIR/$ZIP_NAME.zip"
rm -f "$ZIP_FILE"
# Zip from inside release/ so the archive's top level is the .app bundle.
(cd "$RELEASE_DIR" && zip -r -X -q "$ZIP_NAME.zip" "$APP")

echo "Packaged $RELEASE_DIR/$APP — open it with: open $RELEASE_DIR/$APP"
echo "Zipped $ZIP_FILE"
