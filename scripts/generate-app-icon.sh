#!/bin/sh
# Regenerates Resources/AppIcon.xcassets from the single hand-maintained
# icon source, Resources/AppIcon.png (1024x1024). The generated .xcassets
# is committed, so day-to-day builds do not run this script; run it only
# when AppIcon.png changes. The sizes below match Apple's macOS app-icon
# requirements (iconutil's standard set, minus the .icns step).
set -eu
cd "$(dirname "$0")/../"

SRC="Resources/AppIcon.png"
DEST="Resources/AppIcon.xcassets/AppIcon.appiconset"
rm -rf "$DEST"
mkdir -p "$DEST"

for spec in "16 icon_16x16" "32 icon_16x16@2x" "32 icon_32x32" "64 icon_32x32@2x" \
            "128 icon_128x128" "256 icon_128x128@2x" "256 icon_256x256" \
            "512 icon_256x256@2x" "512 icon_512x512" "1024 icon_512x512@2x"; do
    sips -z "${spec%% *}" "${spec%% *}" "$SRC" \
         --out "$DEST/${spec##* }.png" >/dev/null
done

# Contents.json: one entry per generated PNG.
{
    printf '{\n  "images" : [\n'
    first=1
    for f in "$DEST"/*.png; do
        case "$(basename "$f")" in
            icon_16x16.png)          size="16x16";     scale="1x" ;;
            icon_16x16@2x.png)       size="16x16";     scale="2x" ;;
            icon_32x32.png)          size="32x32";     scale="1x" ;;
            icon_32x32@2x.png)       size="32x32";     scale="2x" ;;
            icon_128x128.png)        size="128x128";   scale="1x" ;;
            icon_128x128@2x.png)     size="128x128";   scale="2x" ;;
            icon_256x256.png)        size="256x256";   scale="1x" ;;
            icon_256x256@2x.png)     size="256x256";   scale="2x" ;;
            icon_512x512.png)        size="512x512";   scale="1x" ;;
            icon_512x512@2x.png)     size="512x512";   scale="2x" ;;
            *) continue ;;
        esac
        [ "$first" -eq 1 ] || printf ',\n'
        first=0
        printf '    {\n      "filename" : "%s",\n      "idiom" : "mac",\n      "scale" : "%s",\n      "size" : "%s"\n    }' \
            "$(basename "$f")" "$scale" "$size"
    done
    printf '\n  ],\n  "info" : {\n    "author" : "xcode",\n    "version" : 1\n  }\n}\n'
} > "$DEST/Contents.json"

echo "Regenerated $DEST from $SRC"
