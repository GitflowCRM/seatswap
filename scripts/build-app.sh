#!/bin/bash
# Builds "Seatswap.app" into build/. Does not install it.
# Usage: scripts/build-app.sh [version]   (a plain build without a version is 0.0.0)
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:-0.0.0}"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Seatswap"
APP="build/Seatswap.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Seatswap"
mkdir -p "$APP/Contents/Helpers"
cp "$(swift build -c release --show-bin-path)/seatswap-launcher" "$APP/Contents/Helpers/seatswap-launcher"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Seatswap</string>
  <key>CFBundleDisplayName</key><string>Seatswap</string>
  <key>CFBundleIdentifier</key><string>local.seatswap</string>
  <key>CFBundleExecutable</key><string>Seatswap</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --deep -s - "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
echo "Built: $APP"
