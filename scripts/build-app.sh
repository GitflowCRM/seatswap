#!/bin/bash
# Builds "Seatswap.app" into build/. Does not install it.
# Usage: scripts/build-app.sh [version] [--identity "<codesigning identity>"]
#   A plain build without a version is 0.0.0. Without --identity the app is signed ad hoc,
#   which is for local use only. With it the app is signed for release (hardened runtime, timestamp).
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:-0.0.0}"
IDENTITY=""
if [ "${2:-}" = "--identity" ]; then
  IDENTITY="${3:-}"
  [ -n "$IDENTITY" ] || { echo "--identity needs a signing identity." >&2; exit 2; }
fi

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

if [ -n "$IDENTITY" ]; then
  # Inside out: the helper first, then the app. No --deep.
  codesign --force --timestamp --options runtime --sign "$IDENTITY" "$APP/Contents/Helpers/seatswap-launcher"
  codesign --force --timestamp --options runtime --sign "$IDENTITY" "$APP"
else
  codesign --force --deep -s - "$APP"
fi
codesign --verify --deep --strict --verbose=2 "$APP"
echo "Built: $APP"
