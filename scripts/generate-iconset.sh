#!/bin/bash
# Renders Assets/AppIcon.iconset/*.png from docs/assets/icon.svg
# using only macOS built-ins (qlmanage to rasterize the SVG, sips
# to resize). The PNGs are generated, not stored in the repository;
# build-app.sh runs this automatically when the iconset is missing.
set -euo pipefail

cd "$(dirname "$0")/.."

SVG="docs/assets/icon.svg"
ICONSET="Assets/AppIcon.iconset"

if [ ! -f "$SVG" ]; then
    echo "error: $SVG not found" >&2
    exit 1
fi
for tool in qlmanage sips; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "error: $tool not found (this script needs macOS)" >&2
        exit 1
    fi
done

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Rasterize at 1024px. qlmanage names the output after the source
# file: icon.svg.png in the output directory.
qlmanage -t -s 1024 -o "$TMP_DIR" "$SVG" >/dev/null 2>&1 || true
MASTER=""
for candidate in "$TMP_DIR/icon.svg.png" "$TMP_DIR/icon.png"; do
    if [ -f "$candidate" ]; then
        MASTER="$candidate"
        break
    fi
done
if [ -z "$MASTER" ]; then
    # Fall back to sips' own format conversion.
    if sips -s format png "$SVG" --out "$TMP_DIR/icon.png" >/dev/null 2>&1 \
        && [ -f "$TMP_DIR/icon.png" ]; then
        MASTER="$TMP_DIR/icon.png"
    else
        echo "error: could not rasterize $SVG with qlmanage or sips" >&2
        exit 1
    fi
fi

# Normalize the master to exactly 1024x1024 PNG.
sips -z 1024 1024 "$MASTER" --out "$TMP_DIR/master.png" >/dev/null

mkdir -p "$ICONSET"

# Standard iconutil names and pixel sizes.
generate() {
    name="$1"
    px="$2"
    sips -z "$px" "$px" "$TMP_DIR/master.png" \
        --out "$ICONSET/$name" >/dev/null
}

generate "icon_16x16.png" 16
generate "icon_16x16@2x.png" 32
generate "icon_32x32.png" 32
generate "icon_32x32@2x.png" 64
generate "icon_128x128.png" 128
generate "icon_128x128@2x.png" 256
generate "icon_256x256.png" 256
generate "icon_256x256@2x.png" 512
generate "icon_512x512.png" 512
generate "icon_512x512@2x.png" 1024

echo "Generated $ICONSET from $SVG"
