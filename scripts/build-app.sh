#!/bin/sh
# Builds LLMeter.app from the Swift Package. The result is ad-hoc signed
# (no Apple Developer ID), so Gatekeeper will ask on first launch:
# right-click the app and choose Open, or allow it in
# System Settings > Privacy & Security.
set -eu

cd "$(dirname "$0")/.."

swift build -c release

APP_DIR="build/LLMeter.app"
CONTENTS="$APP_DIR/Contents"
rm -rf "$APP_DIR"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

cp ".build/release/LLMeter" "$CONTENTS/MacOS/LLMeter"

# App icon: the iconset is generated from docs/assets/icon.svg (the
# PNGs are not in the repository), then turned into AppIcon.icns
# with iconutil (part of macOS). Skipped with a note if iconutil
# is missing.
if [ ! -f "Assets/AppIcon.iconset/icon_512x512@2x.png" ]; then
    ./scripts/generate-iconset.sh || echo "Note: iconset generation failed"
fi
if [ -d "Assets/AppIcon.iconset" ] && command -v iconutil >/dev/null 2>&1; then
    iconutil -c icns "Assets/AppIcon.iconset" \
        -o "$CONTENTS/Resources/AppIcon.icns"
else
    echo "Note: skipping app icon (Assets/AppIcon.iconset or iconutil not found)"
fi

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>LLMeter</string>
    <key>CFBundleDisplayName</key>
    <string>LLMeter</string>
    <key>CFBundleIdentifier</key>
    <string>com.jiawenli9411.llmeter</string>
    <key>CFBundleExecutable</key>
    <string>LLMeter</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <!-- Menu-bar-only app: no Dock icon, no main window. -->
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_DIR"

echo "Built $APP_DIR"
echo "Run it with: open $APP_DIR"
