#!/usr/bin/env bash
# Builds PointerAI.app (menu bar app) into mac/build/.
# Usage: ./scripts/build-app.sh            (local self-signed identity, created once on first build)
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

# Sign with one stable identity so macOS keeps the Accessibility permission across rebuilds.
# An ad-hoc signature changes with every build, and macOS then treats each build as a new app.
LOCAL_IDENTITY="Pointer AI Local Signing"
if [ -z "${SIGN_IDENTITY:-}" ]; then
  if ! security find-identity -p codesigning | grep -q "$LOCAL_IDENTITY"; then
    ./scripts/setup-local-signing.sh
  fi
  SIGN_IDENTITY="$LOCAL_IDENTITY"
fi
codesign --force --options runtime --sign "$SIGN_IDENTITY" --identifier ai.pointer.mac "$APP"
echo "Built $APP"
echo "Run: open $APP"
