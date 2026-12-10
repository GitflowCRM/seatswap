#!/bin/bash
# Builds build/Seatswap-<version>.dmg: Seatswap.app and an Applications link, ad-hoc signed.
# Usage: scripts/make-dmg.sh <version>
set -euo pipefail
cd "$(dirname "$0")/.."

if [ $# -ne 1 ] || [ -z "$1" ]; then
  echo "Usage: scripts/make-dmg.sh <version>" >&2
  exit 2
fi
VERSION="$1"

./scripts/build-app.sh "$VERSION"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "build/Seatswap.app" "$STAGE/Seatswap.app"
ln -s /Applications "$STAGE/Applications"

DMG="build/Seatswap-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "Seatswap" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null

echo "DMG: $(pwd)/$DMG"
shasum -a 256 "$DMG"
