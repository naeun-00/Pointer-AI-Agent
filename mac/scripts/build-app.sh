#!/usr/bin/env bash
# Builds PointerAI.app (menu bar app) into mac/build/.
# Usage: ./scripts/build-app.sh            (ad-hoc signature, for local use)
#        SIGN_IDENTITY="Developer ID Application: ..." ./scripts/build-app.sh   (for distribution)
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product PointerAI
BIN="$(swift build -c release --show-bin-path)/PointerAI"
APP="build/PointerAI.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PointerAI"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Pointer AI</string>
  <key>CFBundleDisplayName</key><string>Pointer AI</string>
  <key>CFBundleIdentifier</key><string>ai.pointer.mac</string>
  <key>CFBundleExecutable</key><string>PointerAI</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppTransportSecurity</key>
  <dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict>
</plist>
PLIST

if [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --sign "$SIGN_IDENTITY" "$APP"
else
  # Ad-hoc signature with a fixed designated requirement, so the Accessibility
  # permission can survive rebuilds during development.
  codesign --force --options runtime --sign - --identifier ai.pointer.mac \
    -r='designated => identifier "ai.pointer.mac"' "$APP"
fi
echo "Built $APP"
echo "Run: open $APP"
